// woody-gdb-dap is a native DAP adapter for GDB's machine interface.
// ESP-IDF's vendor GDB and OpenOCD remain external tools selected by the host.
package main

import (
	"bufio"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"os"
	"os/signal"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"
)

type dapRequest struct {
	Seq       int            `json:"seq"`
	Type      string         `json:"type"`
	Command   string         `json:"command"`
	Arguments map[string]any `json:"arguments"`
}
type frameHandle struct {
	thread int
	level  int
}
type variableHandle struct {
	kind   string
	name   string
	thread int
	level  int
}
type adapter struct {
	outMu            sync.Mutex
	seq              atomic.Int64
	mu               sync.Mutex
	mi               *miClient
	frames           map[int]frameHandle
	references       map[int]variableHandle
	nextHandle       int
	breakpoints      map[string][]string
	variableObjects  map[string]bool
	thread           int
	remote           bool
	attached         bool
	stopOnEntry      bool
	continueOnAttach bool
	closing          bool
	terminated       atomic.Bool
}

func newAdapter() *adapter {
	return &adapter{frames: map[int]frameHandle{}, references: map[int]variableHandle{}, breakpoints: map[string][]string{}, variableObjects: map[string]bool{}, thread: 1}
}
func (a *adapter) write(message map[string]any) {
	message["seq"] = a.seq.Add(1)
	data, err := json.Marshal(message)
	if err != nil {
		return
	}
	a.outMu.Lock()
	defer a.outMu.Unlock()
	_, _ = fmt.Fprintf(os.Stdout, "Content-Length: %d\r\n\r\n", len(data))
	_, _ = os.Stdout.Write(data)
}
func (a *adapter) event(name string, body map[string]any) {
	a.write(map[string]any{"type": "event", "event": name, "body": body})
}
func (a *adapter) response(request dapRequest, body map[string]any, err error) {
	result := map[string]any{"type": "response", "request_seq": request.Seq, "command": request.Command, "success": err == nil}
	if err != nil {
		result["message"] = err.Error()
		result["body"] = map[string]any{"error": map[string]any{"id": 1, "format": err.Error(), "showUser": true}}
	} else if body != nil {
		result["body"] = body
	}
	a.write(result)
}
func readDAP(reader *bufio.Reader) (dapRequest, error) {
	length := -1
	headerBytes := 0
	for {
		line, err := reader.ReadString('\n')
		if err != nil {
			return dapRequest{}, err
		}
		headerBytes += len(line)
		if headerBytes > 16384 {
			return dapRequest{}, errors.New("oversized DAP header")
		}
		if line == "\r\n" || line == "\n" {
			break
		}
		parts := strings.SplitN(strings.TrimSpace(line), ":", 2)
		if len(parts) == 2 && strings.EqualFold(parts[0], "Content-Length") {
			length, _ = strconv.Atoi(strings.TrimSpace(parts[1]))
		}
	}
	if length < 0 || length > 16*1024*1024 {
		return dapRequest{}, errors.New("invalid DAP Content-Length")
	}
	body := make([]byte, length)
	if _, err := io.ReadFull(reader, body); err != nil {
		return dapRequest{}, err
	}
	var request dapRequest
	err := json.Unmarshal(body, &request)
	return request, err
}
func (a *adapter) command(value string) (map[string]any, error) {
	a.mu.Lock()
	client := a.mi
	a.mu.Unlock()
	if client == nil {
		return nil, errors.New("GDB is not connected")
	}
	return client.request(value)
}
func (a *adapter) launch(arguments map[string]any, attaching bool) error {
	gdb := stringArgument(arguments, "gdb", "gdb")
	directory := stringArgument(arguments, "cwd", ".")
	program := stringArgument(arguments, "program", "")
	if program == "" {
		return errors.New("program must name a firmware ELF or executable with debug information")
	}
	a.mu.Lock()
	if a.mi != nil {
		a.mu.Unlock()
		return errors.New("a GDB session is already active")
	}
	a.closing = false
	a.mu.Unlock()
	client, err := startMI(gdb, directory, a.record, func(err error) {
		if err != nil {
			a.event("output", map[string]any{"category": "stderr", "output": "GDB exited: " + err.Error() + "\n"})
		}
		if a.terminated.CompareAndSwap(false, true) {
			a.event("terminated", map[string]any{})
		}
	})
	if err != nil {
		return fmt.Errorf("start %s: %w", gdb, err)
	}
	a.mu.Lock()
	a.mi = client
	a.attached = attaching
	a.stopOnEntry = boolArgument(arguments, "stopOnEntry", false)
	a.continueOnAttach = boolArgument(arguments, "continueOnAttach", false)
	a.mu.Unlock()
	// Unsupported cosmetic settings do not make a compatible vendor GDB unusable.
	_, _ = a.command("-gdb-set pagination off")
	_, _ = a.command("-gdb-set confirm off")
	_, _ = a.command("-gdb-set mi-async on")
	if _, err = a.command("-file-exec-and-symbols " + miQuote(program)); err != nil {
		return err
	}
	if _, err = a.command("-environment-cd " + miQuote(directory)); err != nil {
		return err
	}
	if env, ok := arguments["env"].(map[string]any); ok {
		for key, value := range env {
			if value != nil {
				if _, err = a.command("-gdb-set environment " + miQuote(key+"="+text(value))); err != nil {
					return err
				}
			}
		}
	}
	if args, ok := arguments["args"].([]any); ok && len(args) > 0 {
		values := make([]string, 0, len(args))
		for _, arg := range args {
			values = append(values, miQuote(text(arg)))
		}
		if _, err = a.command("-exec-arguments " + strings.Join(values, " ")); err != nil {
			return err
		}
	}
	if files, ok := arguments["gdbInitFiles"].([]any); ok {
		for _, value := range files {
			if _, err = a.command("-interpreter-exec console " + miQuote("source "+strconv.Quote(text(value)))); err != nil {
				return fmt.Errorf("source GDB init: %w", err)
			}
		}
	}
	target := stringArgument(arguments, "target", "")
	if target != "" {
		if strings.ContainsAny(target, " \t\r\n") {
			return errors.New("remote target must be a host:port or device name without whitespace")
		}
		// The target-select command passes its remaining arguments to the target
		// backend verbatim. C-string quoting here would become part of the hostname.
		if _, err = a.command("-target-select remote " + target); err != nil {
			return err
		}
		a.mu.Lock()
		a.remote = true
		a.mu.Unlock()
		if boolArgument(arguments, "resetOnConnect", false) {
			if _, err = a.command("-interpreter-exec console " + miQuote("monitor reset halt")); err != nil {
				return err
			}
		}
	} else if attaching {
		pid := number(arguments["processId"])
		if pid == 0 {
			return errors.New("attach requires target (OpenOCD endpoint) or processId")
		}
		if _, err = a.command(fmt.Sprintf("-target-attach %d", pid)); err != nil {
			return err
		}
	}
	if commands, ok := arguments["setupCommands"].([]any); ok {
		for _, value := range commands {
			command := text(value)
			if item, ok := value.(map[string]any); ok {
				command = text(item["text"])
			}
			if command == "" {
				continue
			}
			if strings.HasPrefix(command, "-") {
				_, err = a.command(command)
			} else {
				_, err = a.command("-interpreter-exec console " + miQuote(command))
			}
			if err != nil {
				return fmt.Errorf("GDB setup command: %w", err)
			}
		}
	}
	a.event("initialized", map[string]any{})
	return nil
}
func (a *adapter) addFrame(thread, level int) int {
	a.mu.Lock()
	defer a.mu.Unlock()
	a.nextHandle++
	a.frames[a.nextHandle] = frameHandle{thread, level}
	return a.nextHandle
}
func (a *adapter) addReference(handle variableHandle) int {
	a.mu.Lock()
	defer a.mu.Unlock()
	a.nextHandle++
	a.references[a.nextHandle] = handle
	return a.nextHandle
}
func (a *adapter) resetReferences(deleteObjects bool) {
	a.mu.Lock()
	objects := make([]string, 0, len(a.variableObjects))
	for name := range a.variableObjects {
		objects = append(objects, name)
	}
	if deleteObjects {
		a.variableObjects = map[string]bool{}
	}
	a.frames = map[int]frameHandle{}
	a.references = map[int]variableHandle{}
	a.mu.Unlock()
	if deleteObjects {
		for _, name := range objects {
			_, _ = a.command("-var-delete " + miQuote(name))
		}
	}
}
func (a *adapter) record(record miRecord) {
	switch record.kind {
	case '~', '@', '&':
		category := "console"
		if record.kind == '@' {
			category = "stdout"
		}
		if record.kind == '&' {
			category = "stderr"
		}
		a.event("output", map[string]any{"category": category, "output": record.stream})
	case '*':
		switch record.class {
		case "running":
			a.mu.Lock()
			thread := a.thread
			a.mu.Unlock()
			a.event("continued", map[string]any{"threadId": thread, "allThreadsContinued": true})
		case "stopped":
			reason := text(record.fields["reason"])
			if strings.HasPrefix(reason, "exited") {
				code := number(record.fields["exit-code"])
				a.event("exited", map[string]any{"exitCode": code})
				if a.terminated.CompareAndSwap(false, true) {
					a.event("terminated", map[string]any{})
				}
				return
			}
			thread := number(record.fields["thread-id"])
			if thread == 0 {
				thread = 1
			}
			a.mu.Lock()
			a.thread = thread
			a.mu.Unlock()
			// GDB stdout must keep reading while MI cleanup requests are in flight.
			a.resetReferences(false)
			dapReason := "pause"
			switch reason {
			case "breakpoint-hit":
				dapReason = "breakpoint"
			case "end-stepping-range", "function-finished":
				dapReason = "step"
			case "signal-received":
				dapReason = "exception"
			case "watchpoint-trigger", "read-watchpoint-trigger", "access-watchpoint-trigger":
				dapReason = "data breakpoint"
			}
			body := map[string]any{"reason": dapReason, "threadId": thread, "allThreadsStopped": true}
			if signal := text(record.fields["signal-name"]); signal != "" {
				body["description"] = signal + " " + text(record.fields["signal-meaning"])
			}
			if id := number(record.fields["bkptno"]); id != 0 {
				body["hitBreakpointIds"] = []int{id}
			}
			a.event("stopped", body)
		}
	case '=':
		if record.class == "thread-created" || record.class == "thread-exited" {
			reason := "started"
			if record.class == "thread-exited" {
				reason = "exited"
			}
			a.event("thread", map[string]any{"reason": reason, "threadId": number(record.fields["id"])})
		}
	}
}
func (a *adapter) handle(request dapRequest) (map[string]any, error) {
	args := request.Arguments
	switch request.Command {
	case "initialize":
		return map[string]any{"supportsConfigurationDoneRequest": true, "supportsConditionalBreakpoints": true, "supportsEvaluateForHovers": true, "supportsSetVariable": false, "supportsTerminateRequest": false, "supportsLoadedSourcesRequest": false, "supportsReadMemoryRequest": false, "exceptionBreakpointFilters": []any{}}, nil
	case "launch", "attach":
		return map[string]any{}, a.launch(args, request.Command == "attach")
	case "configurationDone":
		a.mu.Lock()
		remote, attached, stop, resume := a.remote, a.attached, a.stopOnEntry, a.continueOnAttach
		a.mu.Unlock()
		if remote || attached {
			if resume {
				_, err := a.command("-exec-continue --all")
				return map[string]any{}, err
			}
			return map[string]any{}, nil
		}
		if stop {
			if _, err := a.command("-break-insert -t main"); err != nil {
				return nil, err
			}
		}
		_, err := a.command("-exec-run")
		return map[string]any{}, err
	case "setExceptionBreakpoints":
		return map[string]any{"breakpoints": []any{}}, nil
	case "setBreakpoints":
		source := object(args["source"])
		path := text(source["path"])
		if path == "" {
			return nil, errors.New("source.path is required")
		}
		a.mu.Lock()
		old := a.breakpoints[path]
		a.breakpoints[path] = nil
		a.mu.Unlock()
		if len(old) > 0 {
			if _, err := a.command("-break-delete " + strings.Join(old, " ")); err != nil {
				return nil, err
			}
		}
		result := []any{}
		ids := []string{}
		for _, item := range list(args["breakpoints"]) {
			point := object(item)
			line := number(point["line"])
			command := "-break-insert -f "
			if condition := text(point["condition"]); condition != "" {
				command += "-c " + miQuote(condition) + " "
			}
			body, err := a.command(command + miQuote(fmt.Sprintf("%s:%d", path, line)))
			if err != nil {
				result = append(result, map[string]any{"verified": false, "line": line, "message": err.Error()})
				continue
			}
			breakpoint := object(body["bkpt"])
			id := text(breakpoint["number"])
			ids = append(ids, id)
			verified := text(breakpoint["addr"]) != "<PENDING>" && text(breakpoint["pending"]) == ""
			actualLine := number(breakpoint["line"])
			if actualLine == 0 {
				actualLine = line
			}
			pointResult := map[string]any{"id": number(strings.Split(id, ".")[0]), "verified": verified, "line": actualLine, "source": source}
			if !verified {
				pointResult["message"] = "GDB has not resolved this source location"
			}
			result = append(result, pointResult)
		}
		a.mu.Lock()
		a.breakpoints[path] = ids
		a.mu.Unlock()
		return map[string]any{"breakpoints": result}, nil
	case "threads":
		body, err := a.command("-thread-info")
		if err != nil {
			return nil, err
		}
		threads := []any{}
		for _, item := range list(body["threads"]) {
			thread := object(item)
			name := text(thread["name"])
			if name == "" {
				name = text(thread["target-id"])
			}
			threads = append(threads, map[string]any{"id": number(thread["id"]), "name": name})
		}
		return map[string]any{"threads": threads}, nil
	case "stackTrace":
		thread := number(args["threadId"])
		if thread == 0 {
			a.mu.Lock()
			thread = a.thread
			a.mu.Unlock()
		}
		start := number(args["startFrame"])
		count := number(args["levels"])
		if count <= 0 || count > 100 {
			count = 100
		}
		body, err := a.command(fmt.Sprintf("-stack-list-frames --thread %d %d %d", thread, start, start+count-1))
		if err != nil {
			return nil, err
		}
		frames := []any{}
		for _, item := range list(body["stack"]) {
			frame := unwrap(item, "frame")
			path := text(frame["fullname"])
			if path == "" {
				path = text(frame["file"])
			}
			level := number(frame["level"])
			line := number(frame["line"])
			if line < 1 {
				line = 1
			}
			value := map[string]any{"id": a.addFrame(thread, level), "name": stringOr(text(frame["func"]), text(frame["addr"])), "line": line, "column": 1}
			if path != "" {
				value["source"] = map[string]any{"name": filepath.Base(path), "path": path}
			}
			frames = append(frames, value)
		}
		return map[string]any{"stackFrames": frames, "totalFrames": len(frames) + start}, nil
	case "scopes":
		a.mu.Lock()
		frame, ok := a.frames[number(args["frameId"])]
		a.mu.Unlock()
		if !ok {
			return nil, errors.New("stack frame expired; refresh after stopping")
		}
		reference := a.addReference(variableHandle{kind: "locals", thread: frame.thread, level: frame.level})
		return map[string]any{"scopes": []any{map[string]any{"name": "Locals", "presentationHint": "locals", "variablesReference": reference, "expensive": false}}}, nil
	case "variables":
		return a.variables(args)
	case "evaluate":
		expression := text(args["expression"])
		if text(args["context"]) == "repl" && (strings.HasPrefix(expression, "monitor ") || strings.HasPrefix(expression, "info ") || strings.HasPrefix(expression, "set ")) {
			_, err := a.command("-interpreter-exec console " + miQuote(expression))
			return map[string]any{"result": "", "variablesReference": 0}, err
		}
		frame := frameHandle{thread: 1, level: 0}
		if id := number(args["frameId"]); id != 0 {
			a.mu.Lock()
			value, ok := a.frames[id]
			a.mu.Unlock()
			if !ok {
				return nil, errors.New("frame expired")
			}
			frame = value
		}
		body, err := a.command(fmt.Sprintf("-var-create --thread %d --frame %d - * %s", frame.thread, frame.level, miQuote(expression)))
		if err != nil {
			result, fallbackErr := a.command(fmt.Sprintf("-data-evaluate-expression --thread %d --frame %d %s", frame.thread, frame.level, miQuote(expression)))
			if fallbackErr != nil {
				return nil, fallbackErr
			}
			return map[string]any{"result": text(result["value"]), "variablesReference": 0}, nil
		}
		ref := a.variableReference(body, frame)
		return map[string]any{"result": text(body["value"]), "type": text(body["type"]), "variablesReference": ref}, nil
	case "continue", "next", "stepIn", "stepOut":
		a.resetReferences(true)
		thread := number(args["threadId"])
		if thread == 0 {
			thread = 1
		}
		command := "-exec-continue --all"
		if request.Command == "next" {
			command = fmt.Sprintf("-exec-next --thread %d", thread)
		}
		if request.Command == "stepIn" {
			command = fmt.Sprintf("-exec-step --thread %d", thread)
		}
		if request.Command == "stepOut" {
			command = fmt.Sprintf("-exec-finish --thread %d", thread)
		}
		_, err := a.command(command)
		return map[string]any{"allThreadsContinued": true}, err
	case "pause":
		_, err := a.command("-exec-interrupt --all")
		return map[string]any{}, err
	case "source":
		path := text(object(args["source"])["path"])
		file, err := os.Open(path)
		if err != nil {
			return nil, err
		}
		defer file.Close()
		data, err := io.ReadAll(io.LimitReader(file, 8*1024*1024+1))
		if err != nil {
			return nil, err
		}
		if len(data) > 8*1024*1024 {
			return nil, errors.New("source exceeds 8 MiB preview limit")
		}
		return map[string]any{"content": string(data), "mimeType": "text/plain"}, nil
	case "disconnect", "terminate":
		a.mu.Lock()
		remote, attached := a.remote, a.attached
		a.mu.Unlock()
		if remote || attached {
			_, _ = a.command("-target-detach")
		}
		a.shutdown()
		return map[string]any{}, nil
	case "cancel":
		return map[string]any{}, nil
	default:
		return nil, fmt.Errorf("unsupported DAP command %s", request.Command)
	}
}
func (a *adapter) variableReference(body map[string]any, frame frameHandle) int {
	name := text(body["name"])
	if name != "" {
		a.mu.Lock()
		a.variableObjects[name] = true
		a.mu.Unlock()
	}
	if number(body["numchild"]) == 0 {
		return 0
	}
	return a.addReference(variableHandle{kind: "object", name: name, thread: frame.thread, level: frame.level})
}
func (a *adapter) variables(arguments map[string]any) (map[string]any, error) {
	reference := number(arguments["variablesReference"])
	a.mu.Lock()
	handle, ok := a.references[reference]
	a.mu.Unlock()
	if !ok {
		return nil, errors.New("variable reference expired; the target must be stopped")
	}
	start := number(arguments["start"])
	count := number(arguments["count"])
	if count <= 0 || count > 100 {
		count = 100
	}
	values := []any{}
	if handle.kind == "locals" {
		body, err := a.command(fmt.Sprintf("-stack-list-variables --thread %d --frame %d --all-values", handle.thread, handle.level))
		if err != nil {
			return nil, err
		}
		locals := list(body["variables"])
		end := start + count
		if end > len(locals) {
			end = len(locals)
		}
		if start > len(locals) {
			start = len(locals)
		}
		for _, item := range locals[start:end] {
			local := object(item)
			name := text(local["name"])
			value := text(local["value"])
			kind := text(local["type"])
			childRef := 0
			variable, createErr := a.command(fmt.Sprintf("-var-create --thread %d --frame %d - * %s", handle.thread, handle.level, miQuote(name)))
			if createErr == nil {
				value = text(variable["value"])
				kind = text(variable["type"])
				childRef = a.variableReference(variable, frameHandle{handle.thread, handle.level})
			}
			values = append(values, map[string]any{"name": name, "value": value, "type": kind, "variablesReference": childRef})
		}
	} else {
		body, err := a.command(fmt.Sprintf("-var-list-children --all-values %s %d %d", miQuote(handle.name), start, start+count))
		if err != nil {
			return nil, err
		}
		for _, item := range list(body["children"]) {
			child := unwrap(item, "child")
			childRef := 0
			if number(child["numchild"]) > 0 {
				childRef = a.addReference(variableHandle{kind: "object", name: text(child["name"]), thread: handle.thread, level: handle.level})
			}
			values = append(values, map[string]any{"name": text(child["exp"]), "value": text(child["value"]), "type": text(child["type"]), "variablesReference": childRef})
		}
	}
	return map[string]any{"variables": values}, nil
}
func (a *adapter) shutdown() {
	a.mu.Lock()
	if a.closing {
		a.mu.Unlock()
		return
	}
	a.closing = true
	client := a.mi
	a.mi = nil
	a.mu.Unlock()
	if client != nil {
		client.close()
	}
}
func boolArgument(args map[string]any, key string, fallback bool) bool {
	if value, ok := args[key].(bool); ok {
		return value
	}
	return fallback
}
func stringArgument(args map[string]any, key, fallback string) string {
	if value, ok := args[key].(string); ok && value != "" {
		return value
	}
	return fallback
}
func stringOr(value, fallback string) string {
	if value != "" {
		return value
	}
	return fallback
}
func main() {
	a := newAdapter()
	defer a.shutdown()
	signals := make(chan os.Signal, 1)
	signal.Notify(signals, os.Interrupt, syscall.SIGTERM)
	go func() { <-signals; a.shutdown(); os.Exit(0) }()
	parent := os.Getppid()
	go func() {
		ticker := time.NewTicker(time.Second)
		defer ticker.Stop()
		for range ticker.C {
			if os.Getppid() != parent {
				a.shutdown()
				os.Exit(0)
			}
		}
	}()
	reader := bufio.NewReader(os.Stdin)
	var requests sync.WaitGroup
	slots := make(chan struct{}, 32)
	for {
		request, err := readDAP(reader)
		if err != nil {
			if !errors.Is(err, io.EOF) {
				fmt.Fprintln(os.Stderr, err)
			}
			break
		}
		if request.Type != "request" {
			continue
		}
		slots <- struct{}{}
		requests.Add(1)
		go func(request dapRequest) {
			defer requests.Done()
			defer func() { <-slots }()
			body, err := a.handle(request)
			a.response(request, body, err)
		}(request)
	}
	a.shutdown()
	requests.Wait()
}
