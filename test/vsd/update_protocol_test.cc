// jsoncpp와 함께 격리 실행할 시험이다. 생성한 셸 명령을 실행하지 않는다.
#include "../../vsd/update_protocol.h"

int main() {
    Json::Value data;
    auto parse = [&](const std::string& s, bool overflow = false) {
        return parse_update_line(s, overflow, data);
    };
    if (parse("ERROR:upgrade fail") != UpdateRecord::Error) return 1;
    if (parse(R"({"PROGRESS":100,"MSG":"Error, Bad mainboard_type"})") != UpdateRecord::Error) return 2;
    if (parse(R"({"PROGRESS":100})") != UpdateRecord::Progress || data["PROGRESS"].asInt() != 100) return 3;
    if (parse(R"({"PROGRESS":90})", true) != UpdateRecord::Invalid) return 4;
    if (parse("dpkg output", true) != UpdateRecord::Log) return 5;
    if (parse(R"({"PROGRESS":)") != UpdateRecord::Invalid) return 6;
    if (parse(R"({"PROGRESS":101})") != UpdateRecord::Invalid) return 7;
    if (parse(R"({"PROGRESS":0,"PROGRESS":100})") != UpdateRecord::Invalid) return 8;
    if (parse(R"({"PROGRESS":100} trailing)") != UpdateRecord::Invalid) return 9;
    if (parse(std::string("{\"x\":") + std::string(40, '[') + std::string(40, ']') + "}")
            != UpdateRecord::Invalid) return 10;
    if (update_command("a b'c.deb") != "/opt/cis/bin/fwdriver upgrade '/shared/a b'\\''c.deb'") return 11;
    for (const auto* name : {"", "/a", "../a", "a/../b", "a/..", "a\nb", "a\rb"})
        if (!update_command(name).empty()) return 12;
    if (!update_command(std::string("a\0b", 3)).empty()) return 13;
    if (parse(R"({"PROGRESS":100} extra})") != UpdateRecord::Invalid) return 14;
    if (parse("{\"PROGRESS\":100} \t\r") != UpdateRecord::Progress) return 15;
    if (parse(R"({"PROGRESS":90,"MSG":"ok }"})") != UpdateRecord::Progress) return 16;
    return 0;
}
