/* Developer diagnostic only. It is not linked into Woody.app.
 * Footprint: SDK-declared proc_pid_rusage / RUSAGE_INFO_V4.
 * Explicit opt-in coalition probe ABI: Apple XNU bsd/sys/proc_info_private.h
 * https://github.com/apple-oss-distributions/xnu/blob/main/bsd/sys/proc_info_private.h
 * Coalition semantics: https://github.com/apple-oss-distributions/xnu/blob/main/doc/observability/coalitions.md
 */
#include <libproc.h>
#include <sys/proc_info.h>
#include <sys/resource.h>
#include <sys/sysctl.h>
#include <sys/types.h>
#include <unistd.h>
#include <errno.h>
#include <inttypes.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <time.h>

#ifdef PROC_PIDCOALITIONINFO
#define WOODY_COALITION_FLAVOR PROC_PIDCOALITIONINFO
typedef struct proc_pidcoalitioninfo CoalitionInfo;
#define WOODY_COALITION_IN_SDK 1
#else
/* Deliberately namespaced; do not misrepresent an unpublished flavor as a public SDK declaration. */
#define WOODY_COALITION_FLAVOR 20
typedef struct { uint64_t coalition_id[2]; uint64_t reserved[3]; } CoalitionInfo;
#define WOODY_COALITION_IN_SDK 0
#endif

typedef struct {
    pid_t pid, parent;
    uid_t uid;
    char path[PROC_PIDPATHINFO_MAXSIZE];
    char name[256];
    CoalitionInfo coalition;
    int coalition_ok, coalition_errno;
    int known, descendant, member, selected, core;
    int usage_ok, usage_errno;
    struct rusage_info_v4 usage;
} ProcessRow;

static void quoted(const char *text) {
    putchar('"');
    for (const unsigned char *p=(const unsigned char *)text;*p;p++) {
        if (*p=='"' || *p=='\\') {putchar('\\');putchar(*p);}
        else if (*p=='\n') fputs("\\n",stdout);
        else if (*p=='\r') fputs("\\r",stdout);
        else if (*p=='\t') fputs("\\t",stdout);
        else if (*p<32) printf("\\u%04x",*p);
        else putchar(*p);
    }
    putchar('"');
}
static const char *boolean(int value){return value?"true":"false";}
static int by_pid(const void *a,const void *b){pid_t x=((const ProcessRow *)a)->pid,y=((const ProcessRow *)b)->pid;return (x>y)-(x<y);}
static int coalition_read(pid_t pid,CoalitionInfo *info,int *error) {
    memset(info,0,sizeof(*info));errno=0;
    int size=proc_pidinfo(pid,WOODY_COALITION_FLAVOR,0,info,(int)sizeof(*info));
    if (size!=(int)sizeof(*info)) {*error=errno;return 0;}
    return info->coalition_id[0]!=0 && info->coalition_id[1]!=0;
}
static int shares_coalition(const CoalitionInfo *a,const CoalitionInfo *b) {
    return (a->coalition_id[0] && a->coalition_id[0]==b->coalition_id[0]) || (a->coalition_id[1] && a->coalition_id[1]==b->coalition_id[1]);
}
static const char *role(ProcessRow *row,pid_t root) {
    if(row->pid==root)return "native-app";
    if(strstr(row->path,"WebKit.WebContent") || strstr(row->name,"WebContent"))return "webkit-content";
    if(strstr(row->path,"WebKit.GPU") || strstr(row->name,"WebKit.GPU"))return "webkit-gpu";
    if(strstr(row->path,"WebKit.Networking") || strstr(row->name,"Networking"))return "webkit-networking";
    if(strstr(row->path,"woody-quickjs-host"))return "quickjs-helper";
    if(strstr(row->path,"/Extensions/") && strstr(row->path,"/bin/"))return "go-plugin";
    return "external-tool-or-xpc";
}
static void text_sysctl(const char *key,char *buffer,size_t capacity) {
    size_t size=capacity;buffer[0]=0;
    if(sysctlbyname(key,buffer,&size,NULL,0))snprintf(buffer,capacity,"unavailable");
    buffer[capacity-1]=0;
}

int main(int argc,char **argv) {
    pid_t root=0,known[256];int known_count=0,opt_in=0;
    for(int i=1;i<argc;i++) {
        if(!strcmp(argv[i],"--probe-unpublished-coalition"))opt_in=1;
        else if(!strcmp(argv[i],"--known-pid") && i+1<argc && known_count<256)known[known_count++]=(pid_t)atoi(argv[++i]);
        else if(argv[i][0]!='-' && !root)root=(pid_t)atoi(argv[i]);
        else {fprintf(stderr,"Usage: process-footprint PID [--known-pid PID] [--probe-unpublished-coalition]\n");return 2;}
    }
    if(root<=0){fprintf(stderr,"A live root PID is required\n");return 2;}
    int query_coalition=WOODY_COALITION_IN_SDK || opt_in;
    CoalitionInfo root_coalition={0},probe_coalition={0};int root_coal_errno=0,probe_coal_errno=0;
    int root_coal_ok=query_coalition && coalition_read(root,&root_coalition,&root_coal_errno);
    int probe_coal_ok=query_coalition && coalition_read(getpid(),&probe_coalition,&probe_coal_errno);
    int shared_with_probe=root_coal_ok && probe_coal_ok && shares_coalition(&root_coalition,&probe_coalition);
    int capacity=proc_listallpids(NULL,0)+256;if(capacity<512)capacity=512;
    pid_t *pids=calloc((size_t)capacity,sizeof(pid_t));ProcessRow *rows=calloc((size_t)capacity+257,sizeof(ProcessRow));
    if(!pids || !rows)return 3;
    int count=proc_listallpids(pids,capacity*(int)sizeof(pid_t)),used=0;
    for(int i=0;i<count;i++) {
        if(pids[i]<=0)continue;
        ProcessRow *row=&rows[used++];row->pid=pids[i];
        struct proc_bsdinfo bsd={0};int size=proc_pidinfo(row->pid,PROC_PIDTBSDINFO,0,&bsd,sizeof(bsd));
        if(size==(int)sizeof(bsd)){row->parent=(pid_t)bsd.pbi_ppid;row->uid=bsd.pbi_uid;}
        else row->uid=(uid_t)-1;
        proc_pidpath(row->pid,row->path,sizeof(row->path));proc_name(row->pid,row->name,sizeof(row->name));
        row->known=row->pid==root;
        for(int k=0;k<known_count;k++)if(row->pid==known[k])row->known=1;
        if(query_coalition)row->coalition_ok=coalition_read(row->pid,&row->coalition,&row->coalition_errno);
        row->member=root_coal_ok && row->coalition_ok && !shared_with_probe && shares_coalition(&root_coalition,&row->coalition);
    }
    int changed=1;
    while(changed) {
        changed=0;
        for(int i=0;i<used;i++) {
            if(rows[i].descendant || rows[i].pid==root)continue;
            for(int k=0;k<used;k++)if(rows[k].pid==rows[i].parent && (rows[k].pid==root || rows[k].descendant)) {rows[i].descendant=1;changed=1;break;}
        }
    }
    qsort(rows,(size_t)used,sizeof(ProcessRow),by_pid);
    uint64_t known_bytes=0,core_bytes=0,total_bytes=0;int selected_count=0,missing_usage=0,webkits=0,mismatches=0,unreadable_own=0,root_found=0;
    uid_t own_uid=getuid();
    for(int i=0;i<used;i++) {
        ProcessRow *row=&rows[i];
        if(query_coalition && row->uid==own_uid && !row->coalition_ok)unreadable_own++;
        row->selected=row->known || row->descendant || row->member;
        if(!row->selected)continue;
        selected_count++;
        if(row->pid==root)root_found=1;
        if(root_coal_ok && (row->known || row->descendant) && row->coalition_ok && !shares_coalition(&root_coalition,&row->coalition))mismatches++;
        const char *kind=role(row,root);
        row->core=strcmp(kind,"external-tool-or-xpc")!=0;
        if(!strncmp(kind,"webkit-",7))webkits++;
        errno=0;row->usage_ok=proc_pid_rusage(row->pid,RUSAGE_INFO_V4,(rusage_info_t *)&row->usage)==0;row->usage_errno=errno;
        if(!row->usage_ok){missing_usage++;continue;}
        total_bytes+=row->usage.ri_phys_footprint;
        if(row->core)core_bytes+=row->usage.ri_phys_footprint;
        if(row->known || row->descendant)known_bytes+=row->usage.ri_phys_footprint;
    }
    int complete=root_found && root_coal_ok && !shared_with_probe && !mismatches && !missing_usage && !unreadable_own;
    char model[128],osbuild[128];text_sysctl("hw.model",model,sizeof(model));text_sysctl("kern.osversion",osbuild,sizeof(osbuild));
    uint64_t ram=0;size_t ram_size=sizeof(ram);sysctlbyname("hw.memsize",&ram,&ram_size,NULL,0);
    printf("{\"status\":\"measured\",\"timestampUnix\":%lld,\"rootPID\":%d,\"metric\":\"ri_phys_footprint\",\"api\":\"proc_pid_rusage(RUSAGE_INFO_V4)\",",(long long)time(NULL),root);
    printf("\"machine\":{\"model\":");quoted(model);printf(",\"osBuild\":");quoted(osbuild);printf(",\"physicalMemoryBytes\":%" PRIu64 "},",ram);
    printf("\"coverage\":{\"completeAttribution\":%s,\"coalitionQueryRequested\":%s,\"coalitionFlavorInPublicSDK\":%s,\"usesUnpublishedCoalitionABI\":%s,\"rootCoalitionReadSucceeded\":%s,\"rootSharesProbeCoalition\":%s,",boolean(complete),boolean(query_coalition),boolean(WOODY_COALITION_IN_SDK),boolean(opt_in && !WOODY_COALITION_IN_SDK),boolean(root_coal_ok),boolean(shared_with_probe));
    printf("\"rootResourceCoalitionID\":%" PRIu64 ",\"rootJetsamCoalitionID\":%" PRIu64 ",\"coalitionErrno\":%d,\"knownDescendantCoalitionMismatches\":%d,\"unreadableSameUserCoalitions\":%d,\"missingFootprintProcesses\":%d,\"selectedProcesses\":%d,\"webKitProcesses\":%d,",root_coalition.coalition_id[0],root_coalition.coalition_id[1],root_coal_errno,mismatches,unreadable_own,missing_usage,selected_count,webkits);
    printf("\"reason\":");quoted(!query_coalition?"PROC_PIDCOALITIONINFO is absent from the public SDK; only known PIDs/descendants are attributed":!root_coal_ok?"Coalition query failed; no complete app total is claimed":shared_with_probe?"The app inherited the diagnostic launch coalition; unrelated coalition members were excluded":complete?"Isolated app coalition and known descendants were enumerated; all selected footprints were readable":"Attribution is partial; inspect missing membership/footprint counters");
    printf(",\"coalitionSource\":");quoted("https://github.com/apple-oss-distributions/xnu/blob/main/bsd/sys/proc_info_private.h");
    printf(",\"note\":\"Developer-only coalition ABI is never linked into Woody.app. Per-PID sums do not measure physical key-to-display latency or all globally shared GPU allocations.\"},");
    printf("\"knownProcessFootprintBytes\":%" PRIu64 ",\"attributedCoreFootprintBytes\":%" PRIu64 ",\"attributedInclusiveFootprintBytes\":%" PRIu64 ",\"coreFootprintBytes\":",known_bytes,core_bytes,total_bytes);
    if(complete)printf("%" PRIu64,core_bytes);else fputs("null",stdout);
    fputs(",\"inclusiveFootprintBytes\":",stdout);if(complete)printf("%" PRIu64,total_bytes);else fputs("null",stdout);
    fputs(",\"processes\":[",stdout);int printed=0;
    for(int i=0;i<used;i++)if(rows[i].selected) {
        ProcessRow *row=&rows[i];if(printed++)putchar(',');
        printf("{\"pid\":%d,\"parentPID\":%d,\"name\":",row->pid,row->parent);quoted(row->name);fputs(",\"path\":",stdout);quoted(row->path);fputs(",\"role\":",stdout);quoted(role(row,root));
        printf(",\"knownPID\":%s,\"descendant\":%s,\"coalitionMember\":%s,\"resourceCoalitionID\":%" PRIu64 ",\"jetsamCoalitionID\":%" PRIu64 ",\"footprintBytes\":",boolean(row->known),boolean(row->descendant),boolean(row->member),row->coalition.coalition_id[0],row->coalition.coalition_id[1]);
        if(row->usage_ok)printf("%" PRIu64,row->usage.ri_phys_footprint);else fputs("null",stdout);
        printf(",\"usageErrno\":%d,\"startAbsoluteTime\":%" PRIu64 ",\"lifetimePeakFootprintBytes\":%" PRIu64 ",\"userCPUTime\":%" PRIu64 ",\"systemCPUTime\":%" PRIu64 "}",row->usage_errno,row->usage.ri_proc_start_abstime,row->usage.ri_lifetime_max_phys_footprint,row->usage.ri_user_time,row->usage.ri_system_time);
    }
    fputs("]}\n",stdout);free(pids);free(rows);return root_found?0:1;
}
