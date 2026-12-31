#include "Printing.h"
#include <stdint.h>
int sp_listener(int agent);
int sp_authorized(int fd);
int sp_channel(int server);
int sp_transfer(int sock, int job);

#include <cups/ppd.h>
#include <unistd.h>
#include <stdlib.h>
#include <string.h>
// cupsGetPPD returns thread-local storage. Copy the temporary filename.
static inline char *sp_ppd_copy(const char *queue) {
    const char *file = cupsGetPPD(queue);
    return file ? strdup(file) : NULL;
}
static inline int sp_command(const char *queue, const char *file) {
    cups_option_t *opts = NULL;
    int n = cupsAddOption("document-format","application/vnd.cups-command",0,&opts);
    if (n != 1) return 0;
    int job = cupsPrintFile(queue,file,"SimplePrint maintenance",n,opts);
    cupsFreeOptions(n,opts);
    return job;
}
static inline int sp_active(const char *queue) {
    cups_job_t *jobs = NULL;
    int n = cupsGetJobs(&jobs,queue,0,CUPS_WHICHJOBS_ACTIVE);
    if (n > 0) cupsFreeJobs(n,jobs);
    return n;
}
static inline int sp_job_state(const char *queue,int id) {
    cups_job_t *jobs = NULL;
    int n = cupsGetJobs(&jobs,queue,1,CUPS_WHICHJOBS_ALL);
    int state = 0;
    for (int i=0;i<n;i++) if (jobs[i].id == id) state = jobs[i].state;
    if (n > 0) cupsFreeJobs(n,jobs);
    return state;
}
