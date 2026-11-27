/* Woody QuickJS extension host. No QuickJS libc/std/os modules are exposed. */
#include "quickjs.h"
#include "embedded.h"
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include <unistd.h>
#include <signal.h>
#include <time.h>
#include <sys/select.h>
#include <limits.h>

typedef struct Instance {
    char *id;
    JSRuntime *runtime;
    JSContext *context;
    long long deadline;
    int timed_out;
    int release;
    char *pending_ids[32];
    int pending_count;
    struct Instance *next;
} Instance;

static Instance *instances;
static JSRuntime *control_runtime;
static JSContext *control;

static long long now_ns(void) {
    struct timespec time; clock_gettime(CLOCK_MONOTONIC, &time);
    return (long long)time.tv_sec * 1000000000LL + time.tv_nsec;
}

static int interrupt_job(JSRuntime *runtime, void *opaque) {
    (void)runtime;
    Instance *instance = opaque;
    if (instance->deadline && now_ns() > instance->deadline) { instance->timed_out = 1; return 1; }
    return 0;
}

static void write_frame(const char *body, size_t length) {
    fprintf(stdout, "Content-Length: %zu\r\n\r\n", length);
    fwrite(body, 1, length, stdout);
    fflush(stdout);
}

static void write_value(JSContext *context, JSValueConst value) {
    JSValue json = JS_JSONStringify(context, value, JS_UNDEFINED, JS_UNDEFINED);
    size_t length = 0;
    const char *body = JS_ToCStringLen(context, &length, json);
    if (body) { write_frame(body, length); JS_FreeCString(context, body); }
    JS_FreeValue(context, json);
}

static void respond(JSValueConst id, JSValue result, int error, const char *message) {
    if (JS_IsUndefined(id)) { JS_FreeValue(control, result); return; }
    JSValue object = JS_NewObject(control);
    JS_SetPropertyStr(control, object, "jsonrpc", JS_NewString(control, "2.0"));
    JS_SetPropertyStr(control, object, "id", JS_DupValue(control, id));
    if (error) {
        JSValue failure = JS_NewObject(control);
        JS_SetPropertyStr(control, failure, "code", JS_NewInt32(control, error));
        JS_SetPropertyStr(control, failure, "message", JS_NewString(control, message ? message : "Extension host failure"));
        JS_SetPropertyStr(control, object, "error", failure);
        JS_FreeValue(control, result);
    } else JS_SetPropertyStr(control, object, "result", result);
    write_value(control, object);
    JS_FreeValue(control, object);
}

static void dump_exception(JSContext *context) {
    JSValue exception = JS_GetException(context);
    const char *text = JS_ToCString(context, exception);
    if (text) { fprintf(stderr, "QuickJS: %s\n", text); JS_FreeCString(context, text); }
    JSValue stack = JS_GetPropertyStr(context, exception, "stack");
    text = JS_ToCString(context, stack);
    if (text) { fprintf(stderr, "%s\n", text); JS_FreeCString(context, text); }
    JS_FreeValue(context, stack); JS_FreeValue(context, exception);
}

static JSValue emit_rpc(JSContext *context, JSValueConst this_value, int argc, JSValueConst *argv) {
    (void)this_value;
    if (argc < 1) return JS_UNDEFINED;
    size_t length;
    const char *body = JS_ToCStringLen(context, &length, argv[0]);
    if (!body) return JS_EXCEPTION;
    Instance *instance = JS_GetContextOpaque(context);
    if (instance && instance->timed_out) { JS_FreeCString(context, body); return JS_UNDEFINED; }
    JSValue object = JS_ParseJSON(control, body, length, "<outgoing>");
    if (!JS_IsException(object)) {
        JSValue method = JS_GetPropertyStr(control, object, "method"), id = JS_GetPropertyStr(control, object, "id");
        if (instance && JS_IsUndefined(method) && JS_IsString(id)) {
            const char *request_id = JS_ToCString(control, id);
            for (int index = 0; index < instance->pending_count; index++) if (!strcmp(instance->pending_ids[index], request_id)) {
                free(instance->pending_ids[index]);
                instance->pending_ids[index] = instance->pending_ids[--instance->pending_count];
                break;
            }
            JS_FreeCString(control, request_id);
        }
        JS_FreeValue(control, method); JS_FreeValue(control, id);
    } else JS_FreeValue(control, JS_GetException(control));
    JS_FreeValue(control, object);
    write_frame(body, length);
    JS_FreeCString(context, body);
    return JS_UNDEFINED;
}

static JSValue release_runtime(JSContext *context, JSValueConst this_value, int argc, JSValueConst *argv) {
    (void)this_value; (void)argc; (void)argv;
    Instance *instance = JS_GetContextOpaque(context);
    if (instance) instance->release = 1;
    return JS_UNDEFINED;
}

static char *read_source(const char *path, size_t *length) {
    FILE *file = fopen(path, "rb");
    if (!file) return NULL;
    if (fseek(file, 0, SEEK_END) || ftell(file) < 0) { fclose(file); return NULL; }
    *length = (size_t)ftell(file);
    if (*length > 8 * 1024 * 1024) { fclose(file); return NULL; }
    rewind(file);
    char *source = malloc(*length + 1);
    if (!source) { fclose(file); return NULL; }
    size_t got = fread(source, 1, *length, file);
    fclose(file);
    if (got != *length) { free(source); return NULL; }
    source[*length] = 0;
    return source;
}

static char *normalize_module(JSContext *context, const char *base, const char *name, void *opaque) {
    (void)opaque;
    if (!strcmp(name, "woody:host")) return js_strdup(context, name);
    char path[PATH_MAX];
    if (name[0] == '/') snprintf(path, sizeof(path), "%s", name);
    else if (name[0] == '.') {
        const char *slash = strrchr(base, '/');
        if (slash) snprintf(path, sizeof(path), "%.*s/%s", (int)(slash - base), base, name);
        else snprintf(path, sizeof(path), "%s", name);
    } else { JS_ThrowReferenceError(context, "Only relative modules and woody:host are available: %s", name); return NULL; }
    char resolved[PATH_MAX];
    if (!realpath(path, resolved)) { JS_ThrowReferenceError(context, "Module does not exist: %s", path); return NULL; }
    return js_strdup(context, resolved);
}

static JSModuleDef *load_module(JSContext *context, const char *name, void *opaque) {
    (void)opaque;
    char *source = NULL;
    const char *text;
    size_t length;
    if (!strcmp(name, "woody:host")) { text = (const char *)woody_host_module; length = sizeof(woody_host_module) - 1; }
    else {
        source = read_source(name, &length);
        if (!source) { JS_ThrowReferenceError(context, "Cannot read module %s", name); return NULL; }
        text = source;
    }
    JSValue value = JS_Eval(context, text, length, name, JS_EVAL_TYPE_MODULE | JS_EVAL_FLAG_COMPILE_ONLY);
    free(source);
    if (JS_IsException(value)) return NULL;
    JSModuleDef *module = JS_VALUE_GET_PTR(value);
    JS_FreeValue(context, value);
    return module;
}

static Instance *create_instance(const char *id) {
    Instance *instance = calloc(1, sizeof(*instance));
    if (!instance) return NULL;
    instance->id = strdup(id);
    instance->runtime = JS_NewRuntime();
    if (!instance->runtime) { free(instance->id); free(instance); return NULL; }
    JS_SetMemoryLimit(instance->runtime, 32 * 1024 * 1024);
    JS_SetMaxStackSize(instance->runtime, 1024 * 1024);
    JS_SetInterruptHandler(instance->runtime, interrupt_job, instance);
    JS_SetModuleLoaderFunc(instance->runtime, normalize_module, load_module, instance);
    instance->context = JS_NewContext(instance->runtime);
    if (!instance->context) { JS_FreeRuntime(instance->runtime); free(instance->id); free(instance); return NULL; }
    JS_SetContextOpaque(instance->context, instance);
    JSValue global = JS_GetGlobalObject(instance->context);
    JS_SetPropertyStr(instance->context, global, "__sendRPC", JS_NewCFunction(instance->context, emit_rpc, "__sendRPC", 1));
    JS_SetPropertyStr(instance->context, global, "__releaseRuntime", JS_NewCFunction(instance->context, release_runtime, "__releaseRuntime", 0));
    JS_FreeValue(instance->context, global);
    instance->deadline = now_ns() + 50 * 1000000LL;
    JSValue result = JS_Eval(instance->context, (const char *)woody_bootstrap, sizeof(woody_bootstrap) - 1, "woody-bootstrap.js", JS_EVAL_TYPE_GLOBAL);
    instance->deadline = 0;
    if (JS_IsException(result)) {
        dump_exception(instance->context); JS_FreeValue(instance->context, result);
        JS_FreeContext(instance->context); JS_FreeRuntime(instance->runtime); free(instance->id); free(instance); return NULL;
    }
    JS_FreeValue(instance->context, result);
    instance->next = instances; instances = instance;
    return instance;
}

static void call_global(Instance *instance, const char *name, JSValue argument, int argc) {
    JSContext *context = instance->context;
    JSValue global = JS_GetGlobalObject(context);
    JSValue function = JS_GetPropertyStr(context, global, name);
    instance->deadline = now_ns() + 50 * 1000000LL;
    JSValue result = JS_Call(context, function, global, argc, &argument);
    instance->deadline = 0;
    if (JS_IsException(result)) dump_exception(context);
    JS_FreeValue(context, result); JS_FreeValue(context, argument);
    JS_FreeValue(context, function); JS_FreeValue(context, global);
}

static void pump_jobs(void) {
    for (Instance *instance = instances; instance; instance = instance->next) {
        for (int count = 0; count < 256 && !instance->release && !instance->timed_out && JS_IsJobPending(instance->runtime); count++) {
            JSContext *job_context;
            instance->deadline = now_ns() + 50 * 1000000LL;
            int result = JS_ExecutePendingJob(instance->runtime, &job_context);
            instance->deadline = 0;
            if (result < 0) { dump_exception(job_context); break; }
        }
        if (instance->timed_out) { fprintf(stderr, "QuickJS plugin exceeded its 50ms synchronous execution budget\n"); instance->release = 1; }
    }
    Instance **cursor = &instances;
    while (*cursor) {
        Instance *instance = *cursor;
        if (!instance->release) { cursor = &instance->next; continue; }
        *cursor = instance->next;
        for (int index = 0; index < instance->pending_count; index++) {
            JSValue request_id = JS_NewString(control, instance->pending_ids[index]);
            respond(request_id, JS_UNDEFINED, instance->timed_out ? -32012 : -32010,
                    instance->timed_out ? "QuickJS synchronous execution exceeded 50ms; the plugin was stopped" : "Plugin instance stopped");
            JS_FreeValue(control, request_id); free(instance->pending_ids[index]);
        }
        JS_FreeContext(instance->context); JS_FreeRuntime(instance->runtime); free(instance->id); free(instance);
    }
}

static void dispatch_message(const char *body, size_t length) {
    JSValue message = JS_ParseJSON(control, body, length, "<rpc>");
    if (JS_IsException(message)) { dump_exception(control); return; }
    JSValue id = JS_GetPropertyStr(control, message, "id");
    JSValue method_value = JS_GetPropertyStr(control, message, "method");
    const char *method = JS_IsUndefined(method_value) ? NULL : JS_ToCString(control, method_value);
    JSValue parameters = JS_GetPropertyStr(control, message, "params");
    if (!JS_IsObject(parameters)) { JS_FreeValue(control, parameters); parameters = JS_NewObject(control); }
    Instance *target = NULL;
    if (method && !strcmp(method, "host/initialize")) {
        const char *initial = "{\"protocolVersion\":\"1.0\",\"runtimeKind\":\"quickjs\",\"capabilities\":[\"commands\",\"documents\",\"tasks\",\"buildProviders\",\"debugAdapters\",\"views\",\"workbench\"]}";
        JSValue result = JS_ParseJSON(control, initial, strlen(initial), "<initialize>");
        respond(id, result, 0, NULL);
    } else if (method && !strcmp(method, "host/initialized")) {
        /* Notification: handshake is complete. */
    } else {
        JSValue context = JS_GetPropertyStr(control, parameters, "context");
        JSValue instance_value = JS_GetPropertyStr(control, JS_IsObject(context) ? context : parameters, "instanceId");
        const char *instance_id = JS_IsString(instance_value) ? JS_ToCString(control, instance_value) : NULL;
        if (instance_id) {
            for (Instance *instance = instances; instance; instance = instance->next) if (!strcmp(instance->id, instance_id)) { target = instance; break; }
            if (!target && method && !strcmp(method, "plugin/activate")) target = create_instance(instance_id);
        } else if (!method && JS_IsString(id)) {
            const char *response_id = JS_ToCString(control, id);
            for (Instance *instance = instances; instance; instance = instance->next) {
                size_t size = strlen(instance->id);
                if (!strncmp(response_id, "p:", 2) && !strncmp(response_id + 2, instance->id, size) && response_id[size + 2] == ':') { target = instance; break; }
            }
            JS_FreeCString(control, response_id);
        }
        if (target) {
            if (method && JS_IsString(id) && target->pending_count < 32) {
                const char *request_id = JS_ToCString(control, id);
                target->pending_ids[target->pending_count++] = strdup(request_id);
                JS_FreeCString(control, request_id);
            }
            JSValue target_message = JS_ParseJSON(target->context, body, length, "<rpc>");
            call_global(target, "__woodyReceive", target_message, 1);
        } else if (method) respond(id, JS_UNDEFINED, -32010, "Plugin instance not found or could not be started");
        if (instance_id) JS_FreeCString(control, instance_id);
        JS_FreeValue(control, instance_value); JS_FreeValue(control, context);
    }
    if (method) JS_FreeCString(control, method);
    JS_FreeValue(control, method_value); JS_FreeValue(control, parameters); JS_FreeValue(control, id); JS_FreeValue(control, message);
    pump_jobs();
}

int main(void) {
    signal(SIGPIPE, SIG_IGN);
    control_runtime = JS_NewRuntime(); control = JS_NewContext(control_runtime);
    char *buffer = NULL; size_t used = 0, capacity = 0;
    for (;;) {
        pump_jobs();
        long delay_ms = -1;
        for (Instance *instance = instances; instance; instance = instance->next) {
            call_global(instance, "__woodyTick", JS_UNDEFINED, 0);
            JSValue global = JS_GetGlobalObject(instance->context), function = JS_GetPropertyStr(instance->context, global, "__woodyNextTimer");
            JSValue value = JS_Call(instance->context, function, global, 0, NULL);
            int64_t next = -1; JS_ToInt64(instance->context, &next, value);
            JS_FreeValue(instance->context, value); JS_FreeValue(instance->context, function); JS_FreeValue(instance->context, global);
            if (JS_IsJobPending(instance->runtime)) next = 0;
            if (next >= 0 && (delay_ms < 0 || next < delay_ms)) delay_ms = (long)next;
        }
        struct timeval timeout = {delay_ms / 1000, (delay_ms % 1000) * 1000};
        fd_set input; FD_ZERO(&input); FD_SET(STDIN_FILENO, &input);
        int ready = select(STDIN_FILENO + 1, &input, NULL, NULL, delay_ms < 0 ? NULL : &timeout);
        if (ready < 0) break;
        if (!ready) continue;
        if (capacity - used < 8192) { capacity = used + 16384; char *next = realloc(buffer, capacity); if (!next) break; buffer = next; }
        ssize_t count = read(STDIN_FILENO, buffer + used, capacity - used - 1);
        if (count <= 0) break;
        used += (size_t)count; buffer[used] = 0;
        for (;;) {
            char *separator = strstr(buffer, "\r\n\r\n");
            if (!separator) break;
            size_t header_length = (size_t)(separator - buffer) + 4;
            char *header = strndup(buffer, header_length), *line = header;
            long body_length = -1;
            while (line && *line) { if (!strncasecmp(line, "Content-Length:", 15)) body_length = strtol(line + 15, NULL, 10); char *end = strstr(line, "\r\n"); line = end ? end + 2 : NULL; }
            free(header);
            if (body_length < 0 || body_length > 16 * 1024 * 1024) { fprintf(stderr, "Invalid Content-Length\n"); goto cleanup; }
            if (used < header_length + (size_t)body_length) break;
            dispatch_message(buffer + header_length, (size_t)body_length);
            size_t consumed = header_length + (size_t)body_length;
            memmove(buffer, buffer + consumed, used - consumed); used -= consumed; buffer[used] = 0;
        }
        if (used > 16 * 1024 * 1024 + 8192) { fprintf(stderr, "RPC buffer limit exceeded\n"); break; }
    }
cleanup:
    free(buffer);
    for (Instance *instance = instances; instance; instance = instance->next) instance->release = 1;
    pump_jobs(); JS_FreeContext(control); JS_FreeRuntime(control_runtime);
    return 0;
}
