#include <stdio.h>
#include "Receiver.h"
#include <launch.h>
#include <libproc.h>
#include <sys/socket.h>
#include <sys/socketvar.h>
#include <sys/sysctl.h>
#include <sys/stat.h>
#include <sys/un.h>
#include <netinet/in.h>
#include <netinet/in_systm.h>
#include <netinet/ip.h>
#include <netinet/in_pcb.h>
#include <netinet/ip_var.h>
#include <netinet/tcp.h>
#include <netinet/tcpip.h>
#include <netinet/tcp_fsm.h>
#include <netinet/tcp_timer.h>
#include <netinet/tcp_var.h>
#include <arpa/inet.h>
#include <errno.h>
#include <fcntl.h>
#include <unistd.h>
#include <stdlib.h>
#include <string.h>

static int allowed(uid_t uid) {
    return uid == 0 || uid == 26 || uid == getuid();
}

static int loop(struct sockaddr_in a) {
    return a.sin_family == AF_INET && a.sin_addr.s_addr == htonl(INADDR_LOOPBACK);
}

static int endpoint(int fd, struct sockaddr_in *local) {
    socklen_t len = sizeof(*local);
    return !getsockname(fd,(struct sockaddr *)local,&len) && len == sizeof(*local)
        && loop(*local) && local->sin_port == htons(49371);
}

static int adopt(int agent, int result, int *fds, size_t count) {
    int fd = -1;
    struct sockaddr_in local = { .sin_len=sizeof(local), .sin_family=AF_INET,
        .sin_addr.s_addr=htonl(INADDR_LOOPBACK), .sin_port=htons(49371) };
    if (!result) {
        if (count == 1) fd = fds[0];
        else for (size_t i=0;i<count;i++) close(fds[i]);
    } else if (!agent && result == ESRCH) {
        fd = socket(AF_INET, SOCK_STREAM, IPPROTO_TCP);
        if (fd < 0) return -1;
        if (bind(fd,(struct sockaddr *)&local,sizeof(local)) || listen(fd,32)) {
            int error = errno; close(fd); errno = error; return -1;
        }
    } else { errno = result; return -1; }
    struct socket_fdinfo own;
    if (fd < 0 || !endpoint(fd,&local) ||
        proc_pidfdinfo(getpid(),fd,PROC_PIDFDSOCKETINFO,&own,sizeof(own)) != sizeof(own) ||
        own.psi.soi_kind != SOCKINFO_TCP || own.psi.soi_proto.pri_tcp.tcpsi_state != TCPS_LISTEN ||
        fcntl(fd,F_SETFD,FD_CLOEXEC) < 0) {
        if (fd >= 0) close(fd);
        errno = EINVAL; return -1;
    }
    return fd;
}

int sp_listener(int agent) {
    int *fds = NULL;
    size_t count = 0;
    int status = launch_activate_socket("PrintReceiver",&fds,&count);
    int fd = adopt(agent,status,fds,count);
    int error = errno;
    free(fds); errno = error;
    return fd;
}

// Match the client end only. A port by itself is not an identity.
static int matches(uint32_t src, uint16_t sport, uint32_t dst, uint16_t dport,
                   const struct sockaddr_in *peer) {
    return src == peer->sin_addr.s_addr && sport == peer->sin_port &&
        dst == htonl(INADDR_LOOPBACK) && dport == htons(49371);
}

static int recent_first(const void *a,const void *b) {
    pid_t left=*(const pid_t *)a,right=*(const pid_t *)b;
    return (right>left)-(right<left);
}

static int process_owner(const struct sockaddr_in *peer,uid_t *uid) {
    int n = proc_listallpids(NULL,0);
    if (n <= 0 || n > 100000) return 0;
    int capacity = n+128;
    pid_t *ids = calloc(capacity,sizeof(*ids));
    if (!ids) return 0;
    n = proc_listallpids(ids,capacity*sizeof(*ids));
    // New CUPS backends generally have recent PIDs. Check high PIDs first
    // without dropping any candidates or changing how ownership is proven.
    if (n>0 && n<=capacity) qsort(ids,n,sizeof(*ids),recent_first);
    int found = 0;
    for (int i=0;i<n && i<capacity && !found;i++) {
        struct proc_bsdshortinfo before,after;
        if (ids[i]<=0 || proc_pidinfo(ids[i],PROC_PIDT_SHORTBSDINFO,0,&before,sizeof(before))!=sizeof(before)) continue;
        int size = proc_pidinfo(ids[i],PROC_PIDLISTFDS,0,NULL,0);
        if (size<=0 || size>8*1024*1024) continue;
        struct proc_fdinfo *list = malloc(size);
        if (!list) break;
        int bytes = proc_pidinfo(ids[i],PROC_PIDLISTFDS,0,list,size);
        for (int j=0;bytes>0 && bytes<=size && j<bytes/(int)sizeof(*list);j++) {
            if (list[j].proc_fdtype!=PROX_FDTYPE_SOCKET) continue;
            struct socket_fdinfo info;
            if (proc_pidfdinfo(ids[i],list[j].proc_fd,PROC_PIDFDSOCKETINFO,&info,sizeof(info))!=sizeof(info)) continue;
            if (info.psi.soi_kind!=SOCKINFO_TCP || info.psi.soi_family!=AF_INET) continue;
            struct in_sockinfo *in = &info.psi.soi_proto.pri_tcp.tcpsi_ini;
            if (!matches(in->insi_laddr.ina_46.i46a_addr4.s_addr,in->insi_lport,
                         in->insi_faddr.ina_46.i46a_addr4.s_addr,in->insi_fport,peer)) continue;
            if (proc_pidinfo(ids[i],PROC_PIDT_SHORTBSDINFO,0,&after,sizeof(after))==sizeof(after)
                && before.pbsi_uid==after.pbsi_uid && before.pbsi_pid==after.pbsi_pid) {
                *uid=after.pbsi_uid; found=1;
            }
            break;
        }
        free(list);
    }
    free(ids);
    return found;
}

// XNU restricts PIDLISTFDS for other accounts. CUPS may also close its
// descriptor before accept. Require a unique, still-live client socket.
static int kernel_owner(const struct sockaddr_in *peer,uid_t *uid) {
    size_t size=0;
    const char *name="net.inet.tcp.pcblist";
    if (sysctlbyname(name,NULL,&size,NULL,0) || size<sizeof(struct xinpgen) || size>64000000) return 0;
    char *buf=malloc(size);
    if (!buf) return 0;
    int found=0;
    if (!sysctlbyname(name,buf,&size,NULL,0) && size>=sizeof(struct xinpgen)) {
        size_t offset=((struct xinpgen *)buf)->xig_len;
        while (offset>=sizeof(struct xinpgen) && offset<=size && size-offset>=sizeof(struct xtcpcb)) {
            struct xtcpcb *xt=(void *)(buf+offset);
            if (xt->xt_len!=sizeof(*xt)) { found=0; break; }
            struct inpcb *ip=&xt->xt_inp;
            if (xt->xt_socket.xso_family==AF_INET && xt->xt_socket.so_type==SOCK_STREAM &&
                xt->xt_tp.t_state>=TCPS_ESTABLISHED && xt->xt_tp.t_state<TCPS_TIME_WAIT &&
                matches(ip->inp_laddr.s_addr,ip->inp_lport,ip->inp_faddr.s_addr,ip->inp_fport,peer)) {
                *uid=xt->xt_socket.so_uid;
                found++;
            }
            offset+=sizeof(*xt);
        }
    }
    free(buf);
    return found==1;
}

int sp_authorized(int fd) {
    struct sockaddr_in local,peer;
    socklen_t length=sizeof(peer);
    if (!endpoint(fd,&local) || getpeername(fd,(struct sockaddr *)&peer,&length) ||
        length!=sizeof(peer) || !loop(peer) || !peer.sin_port) return 0;
    uid_t uid;
    if (process_owner(&peer,&uid)) return allowed(uid);
    return kernel_owner(&peer,&uid) && allowed(uid);
}

// Hand accepted descriptors to the UI without copying or spooling PDFs.
int sp_channel(int server) {
    struct sockaddr_un addr={.sun_family=AF_UNIX};
    char dir[1024];
    size_t n=confstr(_CS_DARWIN_USER_TEMP_DIR,dir,sizeof(dir));
    if (!n || n>sizeof(dir) || snprintf(addr.sun_path,sizeof(addr.sun_path),"%sSimplePrint.sock",dir)>=sizeof(addr.sun_path)) return -1;
    addr.sun_len=SUN_LEN(&addr);
    int fd=socket(AF_UNIX,SOCK_STREAM,0);
    if (fd<0) return -1;
    fcntl(fd,F_SETFD,FD_CLOEXEC);
    if (server) {
        unlink(addr.sun_path);
        if (!bind(fd,(struct sockaddr *)&addr,addr.sun_len) && !chmod(addr.sun_path,0600) && !listen(fd,16)) return fd;
    } else if (!connect(fd,(struct sockaddr *)&addr,addr.sun_len)) return fd;
    close(fd); return -1;
}

int sp_transfer(int sock,int job) {
    uid_t uid; gid_t gid;
    if (getpeereid(sock,&uid,&gid) || uid!=getuid()) return -1;
    struct timeval timeout={.tv_sec=3};
    setsockopt(sock,SOL_SOCKET,SO_RCVTIMEO,&timeout,sizeof(timeout));
    int yes=1;
    setsockopt(sock,SOL_SOCKET,SO_NOSIGPIPE,&yes,sizeof(yes));
    char marker='P';
    struct iovec io={&marker,1};
    union { struct cmsghdr align; char bytes[CMSG_SPACE(sizeof(int))]; } control={0};
    struct msghdr msg={.msg_iov=&io,.msg_iovlen=1,.msg_control=control.bytes,.msg_controllen=sizeof(control.bytes)};
    struct cmsghdr *c=CMSG_FIRSTHDR(&msg);
    if (job>=0) {
        c->cmsg_level=SOL_SOCKET; c->cmsg_type=SCM_RIGHTS; c->cmsg_len=CMSG_LEN(sizeof(int));
        memcpy(CMSG_DATA(c),&job,sizeof(job));
        if (sendmsg(sock,&msg,0)!=1) return -1;
        // Keep the sender's reference alive until the other process has the FD.
        return recv(sock,&marker,1,0)==1 && marker=='A' ? 0 : -1;
    }
    if (recvmsg(sock,&msg,0)!=1 || !(c=CMSG_FIRSTHDR(&msg)) ||
        c->cmsg_type!=SCM_RIGHTS || c->cmsg_level!=SOL_SOCKET || c->cmsg_len!=CMSG_LEN(sizeof(int))) return -1;
    memcpy(&job,CMSG_DATA(c),sizeof(job));
    struct sockaddr_in local;
    if (!endpoint(job,&local)) { close(job); return -1; }
    if (send(sock,"A",1,0)!=1) { close(job); return -1; }
    return job;
}
