#include "tcpsvr.h"
#include "file_search.h"

#include <iostream>
#include <fstream>
#include <string.h>
#include <errno.h>
#include <signal.h>
#include <unistd.h>
//#include <sys/socket.h>
//#include <sys/un.h>
#include <netinet/in.h>
#include <fcntl.h>
#include <jsoncpp/json/json.h>
#include <sys/utsname.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <net/if.h>
#include <chrono>
#include <thread>
#include <memory>
#include <mutex>
#include <new>
#include <pthread.h>
#include <utility>
#include "update_status.h"
#include "update_protocol.h"

#include "encrypt.h"
#include "util.h"

#define UNUSED(x)           (void)(x)
#define EDGECONF_LOCK       "/tmp/edgeconf.lock"
#define EDGECONF_PATH "/root/shared_v/edgeconf_pim.json"

#define PASSWD_LOCK       "/tmp/.passwd.lock"
#define PASSWD_PATH "/root/shared_v/.passwd"
#define PASSWD_NEXT_PATH PASSWD_PATH ".new"

#define PIMERR_NOERR			0
#define PIMERR_CMD_NOT_FOUND	1
#define PIMERR_FAIL				2
#define PIMERR_FILE_NOT_FOUND	3
#define PIMERR_WRITE_FAIL		4
#define PIMERR_READ_FAIL		5
#define PIMERR_INVALID_PACKET	6

// dpkg는 빈 줄로 패키지를 구분한다. 다른 단락의 버전을 섞지 않는다.
static std::string installed_pim_version(std::istream& status) {
    bool target = false;
    bool installed = false;
    std::string line, version;
    while (std::getline(status, line)) {
        if (line.empty()) {
            if (target && installed && !version.empty()) return version;
            target = installed = false;
            version.clear();
        } else if (line == "Package: pim-mp") {
            target = true;
        } else if (line == "Status: install ok installed" ||
                   line == "Status: hold ok installed") {
            installed = true;
        } else if (line.compare(0, 9, "Version: ") == 0) {
            version = line.substr(9);
        }
    }
    return status.eof() && target && installed ? version : std::string();
}

static int cmd_get_info(const Json::Value& data, std::string& ans) {
    UNUSED(data);
    std::ifstream status("/var/lib/dpkg/status");
    const std::string version = installed_pim_version(status);
    ans = "{\"Version\":";
    ans += version.empty() ? "null" : Json::valueToQuotedString(version.c_str());
    ans += ',';
    {
        ans += "\"Device ID\":";
        int fd = socket(AF_INET, SOCK_DGRAM, 0);
        if(fd < 0) {
            ans += "null";
        } else {
            struct ifreq ifr;
            ifr.ifr_addr.sa_family = AF_INET;
            strncpy(ifr.ifr_name , "wlp1s0" , IFNAMSIZ-1);
            ioctl(fd, SIOCGIFHWADDR, &ifr);
            close(fd);
            char str[16];
            sprintf(str, "%02x%02x%02x%02x%02x%02x",ifr.ifr_hwaddr.sa_data[0],ifr.ifr_hwaddr.sa_data[1],ifr.ifr_hwaddr.sa_data[2],ifr.ifr_hwaddr.sa_data[3],ifr.ifr_hwaddr.sa_data[4],ifr.ifr_hwaddr.sa_data[5]);
            ans += "\"";
            ans += str;
            ans += "\"";
        }
    }
    ans += ',';
    {
        struct utsname buffer;
        ans += "\"kernel version\":";
        if (uname(&buffer) < 0) {
            ans += "null";
        } else {
            ans += "\"";
            ans += buffer.release;
            ans += "\"";
        }
    }
    ans += ',';
    {
        ans += "\"OS version\":";
        std::ifstream ifs("/etc/issue");
        char buf[64];
        if(ifs.is_open()) {
            ifs.getline(buf, 64);
            char *p = strstr(buf, " \\");
            if(p != NULL) {
                *p = 0;
            }
            ans += "\"";
            ans += buf;
            ans += "\"";
        } else {
            ans += "null";
        }
    }
    ans += "}";
    std::cout << ans << std::endl;
    return PIMERR_NOERR;
}

static void json_update(Json::Value& a, const Json::Value& b) {
    if (!a.isObject() || !b.isObject()) return;

    for (const auto& key : b.getMemberNames()) {
        if (a[key].isObject()) {
            json_update(a[key], b[key]);
        } else {
            a[key] = b[key];
        }
    }
}

static bool GetAppConfigPath(std::string &conf_path) {
    std::string json_file = "";
    bool ret=false;
    
    //json_file = EDGECONF_PATH;
    json_file = search_json_file((char*)PATH_JSON, (char*)JSON_NAME_PREFIX, (char*)JSON_NAME_SUFFIX);
    //sprintf(str, "%s/%s*%s", PATH_JSON, JSON_NAME_PREFIX, JSON_NAME_SUFFIX);
    //json_file.find(JSON_NAME_SUFFIX);
    //json_file = search_json_file((char*)PATH_JSON, (char*)JSON_NAME_PREFIX, (char*)JSON_NAME_SUFFIX);
    std::cout << "GLOBAL_EDGECONF_PATH : " << json_file << std::endl;
    if(access(json_file.c_str(),F_OK) == 0){
        conf_path = json_file;
        ret=true;
    }
/*    
    if(access(GLOBAL_EDGECONF_PATH,F_OK) == 0){
        std::ifstream myfile;
        myfile.open(GLOBAL_EDGECONF_PATH);
        if(myfile.is_open())
        {
            getline(myfile,json_file);
            std::cout << "GLOBAL_EDGECONF_PATH : " << json_file << std::endl;
            myfile.close();

            if(access(json_file.c_str(),F_OK) == 0){
                conf_path = json_file;
                ret=true;
            }
        }
    }
*/
    return ret;
}

static int cmd_set_config(const Json::Value& data, std::string& ans) {
    UNUSED(ans);
    int ret = PIMERR_NOERR, retry = 5;
    bool config_adab = false;
    Json::Value config;
    Json::StyledWriter styledWriter;
    std::string prev_json_str, new_json_str;
    std::string json_file = "";    

    if( GetAppConfigPath(json_file) == true) {
        std::string::size_type n;
        n = json_file.find("/edgeconf_");
        if(n == std::string::npos) {
            return PIMERR_FILE_NOT_FOUND;
        }
    } else {
        return PIMERR_FILE_NOT_FOUND;
    }

    while(retry--) {
        int file_desc = open(EDGECONF_LOCK, O_RDWR | O_CREAT | O_EXCL, 0444);
        if (file_desc == -1) {
            std::cout << "File Locked" << std::endl;
            std::this_thread::sleep_for(std::chrono::milliseconds(100));
        } else {
            {
                std::ifstream ifs(json_file);
                Json::Reader reader;
                if(reader.parse(ifs, config, false)==false || !config.isObject()) {
                    // 빈 설정에 요청 값만 더해 덮어쓰면 남은 설정을 모두 잃는다. 그대로 두고 실패를 알린다.
                    std::cerr << "Parsing ERROR" << json_file << std::endl;
                    close(file_desc);
                    unlink(EDGECONF_LOCK);
                    return PIMERR_READ_FAIL;
                }
                ifs.close();
            }

            prev_json_str = styledWriter.write(config);

            json_update(config, data);

            new_json_str = styledWriter.write(config);

            if(prev_json_str==new_json_str) {
                std::cout << "Same config" << std::endl;
            } else {  
                    if (file_desc == -1) {
                    } else {
                        std::ofstream ofs(json_file);
                        
                        ofs << styledWriter.write(config);
                        ofs.close();
                        if(!ofs) {
                            std::cerr << "File Write Fail" << std::endl;
                            ret = PIMERR_WRITE_FAIL;
                        }
                    }
            }

            close(file_desc);
            unlink(EDGECONF_LOCK);
            break;
        }
    }
    if(retry<0) {   // 잠금을 끝내 얻지 못했다. 0 은 마지막 시도에서 얻은 것이다.
        std::cerr << "File Write Fail" << std::endl;
        return PIMERR_WRITE_FAIL;
    }

    if(config_adab==true) {
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wunused-result"
        system("/usr/local/bin/adab reload");
#pragma GCC diagnostic pop 
    }

    return ret;
}

#if 1 /* Pointimage : Added by youstar02 start: 2022/09/18 */
// libpiencrypt 는 1009자 이상에서 죽는다. 제어 문자는 chpasswd 의 다른 줄이나 로그 줄이 될 수 있다.
static bool acceptable_password(const std::string& passwd) {
    if (passwd.empty() || passwd.size() > 255) return false;
    // 비밀번호 파일은 '.' 를 채움 문자로 써서 첫 '.' 앞까지만 읽힌다. 계정과 값이 달라지므로 받지 않는다.
    if (passwd.find('.') != std::string::npos) return false;
    for (unsigned char ch : passwd)
        if (ch < 0x20 || ch == 0x7f) return false;
    return true;
}

// 비밀번호를 셸 명령에 넣지 않고 chpasswd 의 표준 입력으로만 넘긴다.
static bool set_account_password(const std::string& passwd) {
    FILE* pipe = popen("chpasswd", "w");
    // chpasswd 가 먼저 끝났으면 쓸 때 SIGPIPE 로 vsd 가 죽는다. systemd 는 그 종료를 다시 시작하지 않는다.
    void (*old_handler)(int) = signal(SIGPIPE, SIG_IGN);
    if (pipe) fprintf(pipe, "user:%s\n", passwd.c_str());
    bool changed = pipe && pclose(pipe) == 0;
    if (!changed)
        std::cerr << "failed to change the account passwd" << std::endl;
    signal(SIGPIPE, old_handler);
    return changed;
}

// 비밀번호 파일과 user 계정을 함께 바꾼다. 실패하면 둘 다 그대로 둔다.
// libpiencrypt 는 원래 파일을 지우고 새로 쓰며, 쓰지 못해도 성공을 돌려준다. 그래서 옆 파일에 쓰고 다시 읽어
// 확인한 뒤 바꾼다. rename 만 실패하면 계정은 이미 새 값이다. 이전 비밀번호로 다시 요청하면 맞춰진다.
static int save_password(const std::string& passwd) {
    char next[] = PASSWD_NEXT_PATH, first[] = "user";
    char saved[MAX_PASSWD_STRING] = { 0, };

    // 없던 파일에는 암호문의 0 바이트 앞까지만 써진다. 온전히 써지는 초기값을 먼저 넣고 바꾼다.
    unlink(next);
    encrypt_change_passwd(next, first, first);
    encrypt_change_passwd(next, first, (char *)passwd.c_str());
    if (encrypt_get_passwd(next, saved) < 0 || passwd != saved) {
        std::cerr << "failed to write the passwd file" << std::endl;
    } else if (set_account_password(passwd)) {
        if (rename(next, PASSWD_PATH) == 0) {
            sync();
            return PIMERR_NOERR;
        }
        std::cerr << "failed to replace the passwd file" << std::endl;
    }
    unlink(next);
    return PIMERR_WRITE_FAIL;
}

static int cmd_set_password(const Json::Value& data, std::string& ans) {
    UNUSED(ans);
    int ret = PIMERR_NOERR, retry = 5;

	std::string cur_passwd, new_passwd;
    std::string passwd_file = "";    
	passwd_file = PASSWD_PATH;

	if(access((char *)passwd_file.c_str(), F_OK) != 0)
		return PIMERR_CMD_NOT_FOUND;

    while(retry--) {
        int file_desc = open(PASSWD_LOCK, O_RDWR | O_CREAT | O_EXCL, 0444);
        if (file_desc == -1) {
            std::cout << "File Locked" << std::endl;
            std::this_thread::sleep_for(std::chrono::milliseconds(100));
        } 
		else 
		{
			char passwd[MAX_PASSWD_STRING] = { 0, };
			char cur_pw[MAX_PASSWD_STRING] = { 0, };
			char new_pw[MAX_PASSWD_STRING] = { 0, };

			ret = encrypt_get_passwd((char *)passwd_file.c_str(), passwd);
			if(ret < 0)
			{
				std::cout << "failed to get passwd" << std::endl;
				ret = PIMERR_CMD_NOT_FOUND;
				goto err;
			}

			cur_passwd = data["current_pw"].asString();
			printf("get pw : %s(%d), cur pw : %s(%d)\n", passwd, strlen(passwd), (char *)cur_passwd.c_str(), strlen((char *)cur_passwd.c_str()));
			// 전에 '.' 가 든 비밀번호로 바꾼 장비에는 첫 '.' 앞까지만 저장돼 있다. 같은 규칙으로 잘라 비교한다.
			if(cur_passwd.substr(0, cur_passwd.find('.')) != passwd)
			{
				std::cout << "failed to cur passwd" << std::endl;
				ret = PIMERR_CMD_NOT_FOUND;
				goto err;
			}

			new_passwd = data["new_pw"].asString();
			if(!acceptable_password(new_passwd))
			{
				std::cerr << "refused the new passwd" << std::endl;
				ret = PIMERR_INVALID_PACKET;
				goto err;
			}
			printf("get pw : %s(%d), cur pw : %s(%d), new pw : %s(%d)\n", 
					passwd, strlen(passwd), (char *)cur_passwd.c_str(), strlen((char *)cur_passwd.c_str()), (char *)new_passwd.c_str(), strlen((char *)new_passwd.c_str())  );
			ret = save_password(new_passwd);

err:
            close(file_desc);
            unlink(PASSWD_LOCK);
            break;
        }
    }
    if(retry<0) {   // 잠금을 끝내 얻지 못했다. 0 은 마지막 시도에서 얻은 것이다.
        std::cerr << "File Write Fail" << std::endl;
        return PIMERR_WRITE_FAIL;
    }

    return ret;
}

static int cmd_init_password(const Json::Value& data, std::string& ans) {
    UNUSED(ans);
    int ret = PIMERR_NOERR, retry = 5;

    std::string passwd_file = "";    
	passwd_file = PASSWD_PATH;

	if(access((char *)passwd_file.c_str(), F_OK) != 0)
		return PIMERR_CMD_NOT_FOUND;

    while(retry--) {
        int file_desc = open(PASSWD_LOCK, O_RDWR | O_CREAT | O_EXCL, 0444);
        if (file_desc == -1) {
            std::cout << "File Locked" << std::endl;
            std::this_thread::sleep_for(std::chrono::milliseconds(100));
        } 
		else 
		{
			// 현재 값은 확인하지 않는다. 읽지 못하는 파일도 초기화로 고친다.
			ret = save_password("user");
            close(file_desc);
            unlink(PASSWD_LOCK);
            break;
        }
    }
    if(retry<0) {   // 잠금을 끝내 얻지 못했다. 0 은 마지막 시도에서 얻은 것이다.
        std::cerr << "File Write Fail" << std::endl;
        return PIMERR_WRITE_FAIL;
    }

    return ret;
}
#endif /* Pointimage : Added by youstar02 end  : 2022/09/18 */

#include <sstream>

static int cmd_get_config(const Json::Value& data, std::string& ans) {
    UNUSED(data);
    std::string json_file = "";
    if( GetAppConfigPath(json_file) == false) {
        std::cout << "CONF JSON PATH ERROR" << std::endl;
        return PIMERR_FILE_NOT_FOUND;
    }

    Json::Value config;
    {
        std::ifstream ifs(json_file);
        Json::Reader reader;
        if(reader.parse(ifs, config, false)==false) {
            std::cout << "CONF JSON PARSE ERROR" << std::endl;
            return PIMERR_READ_FAIL;
        }
        ifs.close();
    }
    Json::StreamWriterBuilder builder;
    builder["commentStyle"] = "None";
    builder["indentation"] = "";
    std::unique_ptr<Json::StreamWriter> writer(builder.newStreamWriter());
    std::stringstream ss;
    writer->write(config, &ss);
    ans = ss.str();
    std::cout << ans << std::endl;
    return PIMERR_NOERR;
}

static int cmd_get_some_config(const Json::Value& data, std::string& ans) {
    std::string json_file = "";
    if( GetAppConfigPath(json_file) == false) {
        std::cout << "ERROR" << std::endl;
        return PIMERR_FILE_NOT_FOUND;
    }

    Json::Value config;
    {
        std::ifstream ifs(json_file);
        Json::Reader reader;
        if(reader.parse(ifs, config, false)==false) {
            std::cout << "ERROR" << std::endl;
            return PIMERR_READ_FAIL;
        }
        ifs.close();
    }

    if(!data.isString()) {
        std::cout << "ERROR" << std::endl;
        return PIMERR_INVALID_PACKET;
    }

    std::string str_path = data.asString();
	Json::Value rd_value = Json::Path(str_path).resolve(config, Json::ValueType::nullValue);
    if(rd_value.isNull()) {
        std::cout << "ERROR" << std::endl;
        return PIMERR_FAIL;
    }

    Json::StreamWriterBuilder builder;
    builder["commentStyle"] = "None";
    builder["indentation"] = "";
    std::unique_ptr<Json::StreamWriter> writer(builder.newStreamWriter());
    std::stringstream ss;
    writer->write(rd_value, &ss);
    ans = ss.str();
    std::cout << ans << std::endl;
    return PIMERR_NOERR;
}


using UpdateClock = std::chrono::steady_clock;

struct UpdateJob {
    std::mutex mutex;
    UpdateState state;
    std::string progress;
    UpdateClock::time_point started;
    long elapsed = 0;
    unsigned long sequence = 0;
    bool delay_logged = false;

    long seconds() const {
        return std::chrono::duration_cast<std::chrono::seconds>(UpdateClock::now() - started).count();
    }
};

static const auto update_job = std::make_shared<UpdateJob>();

static void update_line(UpdateJob& job, const std::string& line, bool overflow) {
    Json::Value data;
    auto record = parse_update_line(line, overflow, data);
    if (record == UpdateRecord::Log) return;
    std::string json;
    if (record == UpdateRecord::Progress) {
        json = Json::FastWriter().write(data);
        if (json.size() > 1024) record = UpdateRecord::Invalid;
    }
    std::lock_guard<std::mutex> lock(job.mutex);
    if (record == UpdateRecord::Progress) {
        job.progress = std::move(json);
        job.state.progress(data["PROGRESS"].asInt());
    } else {
        if (job.state.available())
            fprintf(stderr, "UPDATE %lu: %s\n", job.sequence,
                    record == UpdateRecord::Error ? "installer error" : "invalid progress");
        job.state.fail();
    }
}

static void run_update(std::shared_ptr<UpdateJob> job, std::string command) {
    int status = -1;
    bool read_error = true;
    try {
        std::unique_ptr<FILE, decltype(&pclose)> pipe(popen(command.c_str(), "r"), pclose);
        if (pipe) {
            std::string line;
            bool overflow = false;
            for (;;) {
                const int ch = fgetc(pipe.get());
                if (ch == '\n' || ch == EOF) {
                    update_line(*job, line, overflow);
                    if (ch == EOF) break;
                    line.clear();
                    overflow = false;
                } else if (line.empty() && (ch == ' ' || ch == '\t' || ch == '\r')) {
                    continue;
                } else if (line.size() >= 1024 || ch == 0) {
                    overflow = true;
                } else {
                    line += static_cast<char>(ch);
                }
            }
            read_error = ferror(pipe.get()) != 0;
            status = pclose(pipe.release());
        }
    } catch (...) {
        // 예상하지 못한 예외에도 파이프를 닫고 실패 상태를 남긴다.
        read_error = true;
    }
    std::lock_guard<std::mutex> lock(job->mutex);
    job->elapsed = job->seconds();
    job->state.finish(status, read_error);
    fprintf(stderr, "UPDATE %lu: exit=%d signal=%d read_error=%d elapsed=%ld ok=%d\n",
            job->sequence, status != -1 && WIFEXITED(status) ? WEXITSTATUS(status) : -1,
            status != -1 && WIFSIGNALED(status) ? WTERMSIG(status) : 0,
            read_error, job->elapsed, job->state.available());
}

// 생성 시점부터 분리해 TCP 처리 스레드가 설치 종료를 기다리지 않게 한다.
static int start_update(const std::shared_ptr<UpdateJob>& job, std::string command) {
    struct Request {
        std::shared_ptr<UpdateJob> job;
        std::string command;
    };
    pthread_attr_t attr;
    int rc = pthread_attr_init(&attr);
    if (rc != 0) return rc;
    rc = pthread_attr_setdetachstate(&attr, PTHREAD_CREATE_DETACHED);
    if (rc == 0) {
        auto* request = new (std::nothrow) Request{job, std::move(command)};
        if (request) {
            pthread_t thread;
            rc = pthread_create(&thread, &attr, [](void* arg) -> void* {
                std::unique_ptr<Request> req(static_cast<Request*>(arg));
                run_update(std::move(req->job), std::move(req->command));
                return nullptr;
            }, request);
            if (rc != 0) delete request;
        } else {
            rc = ENOMEM;
        }
    }
    pthread_attr_destroy(&attr);
    return rc;
}

static int cmd_update(const Json::Value& data, std::string& ans) {
    ans = "{}";
    if (!data.isObject() || !data["FILENAME"].isString()) return PIMERR_INVALID_PACKET;
    std::string command = update_command(data["FILENAME"].asString());
    if (command.empty()) return PIMERR_INVALID_PACKET;

    const auto job = update_job;
    {
        std::lock_guard<std::mutex> lock(job->mutex);
        if (!job->state.begin()) return PIMERR_FAIL;
        job->progress.clear();
        job->started = UpdateClock::now();
        job->elapsed = 0;
        job->delay_logged = false;
        ++job->sequence;
    }
    const int rc = start_update(job, std::move(command));
    if (rc != 0) {
        std::lock_guard<std::mutex> lock(job->mutex);
        job->state.finish(-1, true);
        fprintf(stderr, "UPDATE %lu: thread creation failed (%d)\n", job->sequence, rc);
        return PIMERR_FAIL;
    }
    return PIMERR_NOERR;
}

static const char* phase_name(UpdatePhase phase) {
    switch (phase) {
        case UpdatePhase::Running:   return "RUNNING";
        case UpdatePhase::Finishing: return "FINISHING";
        case UpdatePhase::Delayed:   return "DELAYED";
        case UpdatePhase::Failed:    return "FAILED";
        case UpdatePhase::Exited:    return "EXITED";
        default:                     return "UNKNOWN";
    }
}

static int cmd_get_update_status(const Json::Value& data, std::string& ans) {
    const bool detail = data.isObject() && data["DETAIL"].isBool() && data["DETAIL"].asBool();
    std::lock_guard<std::mutex> lock(update_job->mutex);
    auto& job = *update_job;
    const long elapsed = job.state.running() ? job.seconds() : job.elapsed;
    const auto phase = job.state.phase(elapsed);
    const bool delayed = phase == UpdatePhase::Delayed;
    if (delayed && !job.delay_logged) {
        job.delay_logged = true;
        fprintf(stderr, "UPDATE %lu: still waiting after %ld seconds\n", job.sequence, elapsed);
    }
    if (detail) {
        Json::Value result;
        result["STATE"] = phase_name(phase);
        result["SEQ"] = std::to_string(job.sequence);
        result["RUNNING"] = job.state.running();
        result["ELAPSED_SEC"] = Json::Int64(elapsed);
        ans = Json::FastWriter().write(result);
    } else {
        ans = !delayed && job.state.show_progress() ? job.progress : "{}";
    }
    return !delayed && job.state.available() ? PIMERR_NOERR : PIMERR_FAIL;
}

static int cmd_reset(const Json::Value& data, std::string& ans) {
    UNUSED(data);
    UNUSED(ans);
    std::thread thr = std::thread([](){
        std::this_thread::sleep_for(std::chrono::milliseconds(1000));
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wunused-result"         
        system("reboot");
#pragma GCC diagnostic pop        
    });
    thr.detach();
    return PIMERR_NOERR;
}

static int cmd_strg_clear(const Json::Value& data, std::string& ans) {
    //std::cout <<"echo storage clear!!!" << std::endl;
    UNUSED(data);
    UNUSED(ans);
    std::thread thr = std::thread([](){
        std::this_thread::sleep_for(std::chrono::milliseconds(1000));
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wunused-result"         
        system("rm -f /mnt/*.*");
#pragma GCC diagnostic pop        
    });
    thr.detach();
    return PIMERR_NOERR;

}

static int cmd_event_strg_clear(const Json::Value& data, std::string& ans) {
    //std::cout <<"echo event storage clear!!!" << std::endl;
    UNUSED(data);
    UNUSED(ans);
    std::thread thr = std::thread([](){
        std::this_thread::sleep_for(std::chrono::milliseconds(1000));
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wunused-result"         
        system("rm -f /mnt/event/*.*");
#pragma GCC diagnostic pop        
    });
    thr.detach();
    return PIMERR_NOERR;

}


static int cmd_clean_shared(const Json::Value& data, std::string& ans) {
    UNUSED(ans);
    //std::cout << "cmd_clean_shared " << std::endl;
    std::string prefix="";
    std::string postfix="";

    if(data["PREFIX"].isString()) prefix = data["PREFIX"].asString();
    if(data["POSTFIX"].isString()) postfix = data["POSTFIX"].asString();

    CSearchFile seacher;
    FILE_LIST item_list;
    if(seacher.SearchFileList(item_list, "/shared", prefix, postfix) != 0)
        seacher.RemoveFileList(item_list);
    return PIMERR_NOERR;
}

static int cmd_upload_config(const Json::Value& data, std::string& ans) {
    UNUSED(ans);
    //std::cout << "cmd_upload_config" << std::endl;

    int ret=PIMERR_NOERR;
    std::string fpath     = "/shared/";
    std::string new_fpath = "/root/shared_v/";
    if(data["FNAME"].isString()) {
        fpath     += data["FNAME"].asString();
        new_fpath += data["FNAME"].asString();
    } else
        return PIMERR_INVALID_PACKET;

    if(access(fpath.c_str(),F_OK) != 0) return PIMERR_FILE_NOT_FOUND;   /* 파일이 존재하는지 확인 */
    if(chmod(fpath.c_str(), 0755) < 0) return PIMERR_FAIL;    /* 파일 권한 바꾸기 */
    if(chown(fpath.c_str(), 0, 0) < 0) return PIMERR_FAIL;    /* 파일 소유자 바꾸기 */

    //std::cout << "fpath : "<< fpath << std::endl;
    CSearchFile seacher;
    FILE_LIST item_list;
    if(seacher.SearchFileList(item_list, "/root/shared_v", "edgeconf_", ".json") != 0) /* 존재하는 conf file 삭제 */
        seacher.RemoveFileList(item_list);
    rename(fpath.c_str(), new_fpath.c_str());       /* 파일 이동 */

    return ret;
}

static int cmd_download_config(const Json::Value& data, std::string& ans) {
    UNUSED(data);
    //std::cout << "cmd_download_config " << std::endl;
    CSearchFile seacher;
    FILE_LIST item_list;
    if(seacher.SearchFileList(item_list, "/root/shared_v", "edgeconf_", ".json") != 1) /* 존재하는 conf file 확인 */
        return PIMERR_FILE_NOT_FOUND;
    std::string fpath = item_list.begin()->first;
    std::string fname = fpath.substr(fpath.find_last_of('/')+1);
    std::string new_fpath = "/shared/"+fname;

    {
        std::ifstream src(fpath.c_str(), std::ios::binary);
        std::ofstream dst(new_fpath.c_str(),std::ios::binary);
        dst << src.rdbuf();

        src.close();
        dst.close();
    }

    if(chmod(new_fpath.c_str(), 0755) < 0) return PIMERR_FAIL;    /* 파일 권한 바꾸기 */
    if(chown(new_fpath.c_str(), 0, 0) < 0) return PIMERR_FAIL;    /* 파일 소유자 바꾸기 */

    ans = "{\"FNAME\":\""+fname+"\"}";
    return PIMERR_NOERR;
}

static const struct {
    char cmd[32];
    int (*func)(const Json::Value&, std::string&);
}CMDS[] = {
    {"GET_INFO", cmd_get_info},
    {"SET_CONFIG", cmd_set_config},
    {"GET_CONFIG", cmd_get_config},
    {"GET_SOME_CONFIG", cmd_get_some_config},
    {"UPDATE", cmd_update},
    {"GET_UPDATE_STATUS", cmd_get_update_status},
    {"SET_RESET", cmd_reset},
    {"SET_STRG_CLEAR", cmd_strg_clear},
    {"SET_EVENT_STRG_CLEAR", cmd_event_strg_clear},
    {"CLEAN_SHARED", cmd_clean_shared},
    {"UPLOAD_CONFIG", cmd_upload_config},
    {"DOWNLOAD_CONFIG", cmd_download_config},
    {"SET_PASSWORD", cmd_set_password},
    {"INIT_PASSWORD", cmd_init_password},
    {"", NULL}
};

Tcpsvr::Tcpsvr() {
    run_flag_ = false;
    sock_ = -1;
    update_network_flag_ = false;
    reload_configfile_flag_ = false;
}

Tcpsvr::~Tcpsvr() {
}

bool Tcpsvr::Begin(uint16_t port) {

    if ((sock_ = socket(AF_INET, SOCK_STREAM, 0)) == -1) {
        __LOG(LOG_ALERT, "[TCP][%s:%d] cannot create socket - %s",
              _FILE_, __LINE__, strerror(errno));
        return false;
    }

    std::cout << "sock_ : " << sock_ << ", port : " << (int)port << std::endl;

    struct sockaddr_in svr_addr;
    svr_addr.sin_family = AF_INET;
    svr_addr.sin_port = htons(port);
    svr_addr.sin_addr.s_addr = INADDR_ANY;
    memset(&(svr_addr.sin_zero), 0, 8);

    int opt = 1;
    setsockopt(sock_, SOL_SOCKET, SO_REUSEADDR, &opt, sizeof(opt)); 
    if (bind(sock_, (struct sockaddr *)&svr_addr, sizeof(struct sockaddr)) == -1) {
        // close() may overwrite errno, so keep bind()'s own value first.
        int bind_errno = errno;
        close(sock_);
        __LOG(LOG_ALERT, "[TCP][%s:%d] bind failed on 0.0.0.0:%u - %s",
              _FILE_, __LINE__, (unsigned)port, strerror(bind_errno));
        return false;
    }

    if (listen(sock_, 1) == -1) {
        int listen_errno = errno;
        close(sock_);
        __LOG(LOG_ALERT, "[TCP][%s:%d] listen failed on 0.0.0.0:%u - %s",
              _FILE_, __LINE__, (unsigned)port, strerror(listen_errno));
        return false;
    }

    // Only a start that will actually serve clears the stale command locks.
    // This unlink used to run before socket(), so with Restart=on-failure a
    // start that fails to bind would wipe a live instance's lock up to
    // StartLimitBurst times within seconds.
    unlink(EDGECONF_LOCK);
    unlink(PASSWD_LOCK);

    std::cout << "after accept" << std::endl;

    run_flag_ = true;
    thread_ = std::thread([this](){
        int n;
        char buf[15360];
        struct sockaddr_in client_addr;
        int client = -1, new_client = -1;
        unsigned int sin_size;
        fcntl(sock_, F_SETFL, O_NONBLOCK);
        while(run_flag_) {
            if ((new_client = accept(sock_, (struct sockaddr *)&client_addr, &sin_size)) != -1) {
                std::cout << "connected : " << new_client << std::endl;
                if(client != -1) {
                    close(client);
                }
                client = new_client;
                fcntl(client, F_SETFL, O_NONBLOCK);
            }

            if(client != -1) {
                n = recv(client, buf, sizeof(buf), 0);
                if(n==-1) {
                    switch(errno) {
                        break;
                    case EAGAIN:
                        break;
                    case ECONNRESET:
                        std::cout << "Connection reset by peer" << std::endl;
                        break;
                    default :
                        std::cout << "recv returns -1. errno=" << errno <<  std::endl;
                        break;
                    }
                } else if(n==0) {
                    std::cout << "connection closed : " << client << std::endl;
                    close(client);
                    client = -1;

                    if(update_network_flag_ == true) {
                        update_network_flag_ = false;
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wunused-result"         
                        system("python3 /opt/cis/bin/init.py");
                        system("python3 /opt/cis/bin/update_network.py");
#pragma GCC diagnostic pop                         
                    }

                    if(reload_configfile_flag_ == true) {
                        reload_configfile_flag_ = false;
#pragma GCC diagnostic push
#pragma GCC diagnostic ignored "-Wunused-result"
                        system("python3 /opt/cis/bin/init.py");
                        system("python3 /opt/cis/bin/update_network.py");
#pragma GCC diagnostic pop
                    }
                } else {
                    Json::Reader reader;
                    Json::Value root;
                    std::cout << "received : " << n << std::endl;
                    buf[n] = 0;
                    std::cout << buf << std::endl;
                    if(reader.parse(buf, buf+n, root)==true) {
#if 0
                        for(auto iter=root.begin();iter != root.end();iter++) {
                            std::cout << iter.key() << std::endl;
                        }
#endif
                        std::string cmd = root["REQ"].asString();
                        std::string ans = "{}";
                        int ret = PIMERR_CMD_NOT_FOUND;
                        for(int i=0 ; CMDS[i].func != NULL ; i++) {
                            if(cmd == CMDS[i].cmd) {
                                ret = CMDS[i].func(root["DATA"], ans);
                                if(ret == PIMERR_NOERR) {
                                    if(cmd == "SET_CONFIG") {
                                        if(root["DATA"].isMember("NETWORK")==true) {
                                            update_network_flag_ = true;
                                        }
                                    }else if(cmd == "UPLOAD_CONFIG") {
                                        reload_configfile_flag_ = true;
                                    }
                                }
                                break;
                            }
                        }
                        sprintf(buf, "{\"REP\":\"%s\",\"RET\":%d,\"DATA\":%s}", cmd.c_str(), ret, ans.c_str());
                        send(client, buf, strlen(buf), 0);
                    } else {
                        std::cout << "JSON Parsing Error" << std::endl;
                    }
                }
            }

            std::this_thread::sleep_for(std::chrono::milliseconds(30));
        }
    });
    return true;
}

void Tcpsvr::Stop(void) {
    std::cout << "Tcpsvr::Stop()" << std::endl;
    if(run_flag_==true) { 
        run_flag_ = false;
        thread_.join();
        std::cout << "Tcpsvr::Stop() : run_flag_ = true, sock_ " << sock_ << std::endl;
        close(sock_);
    }
}
