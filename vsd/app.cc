#include "app.h"
#include "util.h"

#include <iostream>
#include <string>
#include <cstring>
#include <cerrno>
#include <cstdlib>

#include <sys/types.h>
#include <sys/stat.h>
#include <unistd.h>
#include <fcntl.h>

// A failed start must not look like a clean stop.  Begin() already returned
// false on a socket, bind or listen failure, but the caller tested it with an
// empty if-body and entered WaitCommand() anyway.  rc.local creates
// /var/run/vsd.pipe with touch, not mkfifo, so read() on that plain file
// returns 0 at EOF and the wait loop spun at 10 Hz forever - systemd kept the
// unit active with no TCP listener and no exit status ever appeared.
int App::Run(void) {
#if 0
    if(config_.Load()==true) {
        if(tcpsvr_.Begin(config_.tcp_port_)==true) {
        }
    } else {
    }
#endif
    if(tcpsvr_.Begin(config_.tcp_port_)==false) {
        __LOG(LOG_ALERT, "[SYS][%s:%d] startup aborted: tcp server begin failed on port %u",
              _FILE_, __LINE__, (unsigned)config_.tcp_port_);
        return EXIT_FAILURE;
    }

    int status = WaitCommand();
    tcpsvr_.Stop();

    return status;
}

int App::WaitCommand(void) {
    int f;
    char buffer[4096];
    const char* fifoname = config_.vsd_pipe_.c_str();
    printf("Fifoname : %s\n", fifoname);
    // rc.local은 부팅 때만 실행된다. quit으로 지운 일반 파일도 재기동 때 준비한다.
    f = open(fifoname, O_RDWR | O_CREAT | O_CLOEXEC | O_NOFOLLOW, 0644);
    if(f < 0) {
        int open_errno = errno;
        __LOG(LOG_ALERT, "[SYS][%s:%d] cannot open command pipe %s - %s",
              _FILE_, __LINE__, fifoname, strerror(open_errno));
        return EXIT_FAILURE;
    }
    while (true) {
        usleep(100000);
        const ssize_t len = read(f, buffer, sizeof(buffer));
        if (len < 0) {
            if (errno == EINTR) continue;
            const int read_errno = errno;
            __LOG(LOG_ALERT, "[SYS][%s:%d] cannot read command pipe %s - %s",
                  _FILE_, __LINE__, fifoname, strerror(read_errno));
            close(f);
            return EXIT_FAILURE;
        }
        if (len == 0) continue;
        const std::string command(buffer, static_cast<size_t>(len));
        std::cout << "recv : " << command << std::endl;
        if (command == "quit\n") break;
    }
    close(f);
    unlink(fifoname);

    return EXIT_SUCCESS;
}
