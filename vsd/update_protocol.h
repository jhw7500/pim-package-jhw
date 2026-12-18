#pragma once

#include <jsoncpp/json/json.h>
#include <memory>
#include <string>

enum class UpdateRecord { Log, Progress, Error, Invalid };

inline UpdateRecord parse_update_line(const std::string& line, bool overflow,
                                      Json::Value& data) {
    if (line.empty()) return overflow ? UpdateRecord::Invalid : UpdateRecord::Log;
    if (line.compare(0, 6, "ERROR:") == 0) return UpdateRecord::Error;
    if (line.front() != '{') return UpdateRecord::Log;
    if (overflow) return UpdateRecord::Invalid;

    Json::CharReaderBuilder builder;
    builder["failIfExtra"] = true;
    builder["rejectDupKeys"] = true;
    builder["stackLimit"] = 32;
    std::unique_ptr<Json::CharReader> reader(builder.newCharReader());
    try {
        if (!reader->parse(line.data(), line.data() + line.size(), &data, nullptr)
                || !data.isObject()) return UpdateRecord::Invalid;
    } catch (const Json::Exception&) {
        return UpdateRecord::Invalid;
    }
    // jsoncpp 1.7.4는 failIfExtra에서도 잘못된 후행 토큰을 무시할 수 있다.
    const auto end = static_cast<std::size_t>(data.getOffsetLimit());
    if (end == 0 || end > line.size() ||
            line.find_first_not_of(" \t\r\n", end) != std::string::npos)
        return UpdateRecord::Invalid;
    const Json::Value& obj = data;
    if (!obj.isMember("PROGRESS")) return UpdateRecord::Log;
    const auto& percent = obj["PROGRESS"];
    if (!percent.isInt() || percent.asInt() < 0 || percent.asInt() > 100)
        return UpdateRecord::Invalid;
    if (obj.isMember("MSG")) {
        if (!obj["MSG"].isString()) return UpdateRecord::Invalid;
        if (obj["MSG"].asString() == "Error, Bad mainboard_type") return UpdateRecord::Error;
    }
    return UpdateRecord::Progress;
}

inline std::string update_command(const std::string& filename) {
    if (filename.empty() || filename.front() == '/' ||
            filename.find_first_of("\r\n\0", 0, 3) != std::string::npos ||
            ("/" + filename + "/").find("/../") != std::string::npos)
        return {};

    std::string command = "/opt/cis/bin/fwdriver upgrade '/shared/";
    for (char c : filename) {
        if (c == '\'') command += "'\\''";
        else command += c;
    }
    command += '\'';
    return command;
}
