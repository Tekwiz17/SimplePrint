#include "../Receiver.c"
#include <assert.h>
#include <sys/wait.h>
int main(void) {
    assert(allowed(0) && allowed(26) && allowed(getuid()));
    assert(!allowed(60001) && !sp_authorized(-1));
    assert(adopt(1,ESRCH,NULL,0)<0 && adopt(0,ENOENT,NULL,0)<0);
    assert(adopt(0,EALREADY,NULL,0)<0 && adopt(1,0,NULL,0)<0);
    int server=adopt(0,ESRCH,NULL,0);
    if (server<0) perror("listener");
    assert(server>=0);
    assert(adopt(0,ESRCH,NULL,0)<0);
    assert(adopt(1,0,&server,1)==server);
    int client=socket(AF_INET,SOCK_STREAM,0);
    struct sockaddr_in dest;
    assert(endpoint(server,&dest));
    assert(!connect(client,(struct sockaddr *)&dest,sizeof(dest)));
    int job=accept(server,NULL,NULL);
    assert(job>=0 && sp_authorized(job) && !sp_authorized(client));
    struct sockaddr_in peer;
    socklen_t len=sizeof(peer);
    assert(!getpeername(job,(struct sockaddr *)&peer,&len));
    uid_t uid;
    assert(process_owner(&peer,&uid) && uid==getuid());
    assert(kernel_owner(&peer,&uid) && uid==getuid());
    assert(!matches(peer.sin_addr.s_addr,peer.sin_port,INADDR_ANY,dest.sin_port,&peer));
    int ui=sp_channel(1),sender=sp_channel(0);
    assert(ui>=0 && sender>=0);
    int recipient=accept(ui,NULL,NULL);
    assert(recipient>=0);
    pid_t tx=fork();
    assert(tx>=0);
    if (!tx) _exit(sp_transfer(sender,job)==0 ? 0 : 1);
    int transferred=sp_transfer(recipient,-1);
    int status; assert(waitpid(tx,&status,0)==tx && status==0);
    assert(transferred>=0 && sp_authorized(transferred));
    // Exercise the kernel ownership path using different real accounts.
    if (getenv("GITHUB_ACTIONS")) {
        alarm(45);
        const char *accounts[]={"nobody","_lp","root"};
        for (int i=0;i<3;i++) {
            pid_t child=fork();
            assert(child>=0);
            if (!child) {
                execl("/usr/bin/sudo","sudo","-n","-u",accounts[i],"/usr/bin/nc","-w","3","127.0.0.1","49371",NULL);
                _exit(2);
            }
            int peerfd=accept(server,NULL,NULL);
            assert(peerfd>=0);
            assert(sp_authorized(peerfd)==(i!=0));
            close(peerfd);
            waitpid(child,NULL,0);
        }
    }
    close(transferred);close(ui);close(sender);close(recipient);close(job);close(client);close(server);
    puts("Receiver tests passed");
}
