//
//  Logger.mm
//  Dumper
//
//  Created by Euclid Jan Guillermo on 12/8/25.
//
//  Modified: every log line is also appended to Documents/DumperLog.txt
//  so results can be read in the Files app (when file sharing is enabled).
//

#include "Logger.h"
#include "Console.h" // Your Console class
#include <cstdarg>
#include <cstdio>
#include <ctime>
#include <string>
#include <mutex>
#import <Foundation/Foundation.h>

// Appends one line to Documents/DumperLog.txt (opened once, flushed on every line).
static void WriteToLogFile(const char* prefix, const std::string& msg) {
    static std::mutex FileMutex;
    static FILE* LogFile = nullptr;
    static bool bTriedOpen = false;

    std::lock_guard<std::mutex> Guard(FileMutex);

    if (!bTriedOpen) {
        bTriedOpen = true;
        @autoreleasepool {
            NSString* Path = [NSHomeDirectory() stringByAppendingPathComponent:@"Documents/DumperLog.txt"];
            LogFile = fopen([Path UTF8String], "a");
            if (LogFile) {
                fprintf(LogFile, "\n===== Dumper session started =====\n");
                fflush(LogFile);
            }
        }
    }

    if (!LogFile)
        return;

    time_t Now = time(nullptr);
    struct tm LocalTime;
    localtime_r(&Now, &LocalTime);
    char TimeBuf[16];
    strftime(TimeBuf, sizeof(TimeBuf), "%H:%M:%S", &LocalTime);

    fprintf(LogFile, "[%s] %s%s\n", TimeBuf, prefix, msg.c_str());
    fflush(LogFile);
}

// Helper to format string and send to console
static void LogToConsole(int type, const char* fmt, va_list args) {
    char buffer[2048];
    vsnprintf(buffer, sizeof(buffer), fmt, args);
    std::string msg(buffer);

    // Type 0 = Info/Default, 1 = Error, 2 = Success/Special
    if (type == 1) {
        Console::Get().logError(msg);
        WriteToLogFile("ERROR: ", msg);
    } else if (type == 2) {
        Console::Get().logInfo(msg); // Reusing logInfo for "Success" style
        WriteToLogFile("OK: ", msg);
    } else {
        Console::Get().log(msg);
        WriteToLogFile("", msg);
    }
}

void LogInfo(const char* fmt, ...) {
    va_list args;
    va_start(args, fmt);
    LogToConsole(0, fmt, args);
    va_end(args);
}

void LogError(const char* fmt, ...) {
    va_list args;
    va_start(args, fmt);
    LogToConsole(1, fmt, args);
    va_end(args);
}

void LogSuccess(const char* fmt, ...) {
    va_list args;
    va_start(args, fmt);
    LogToConsole(2, fmt, args);
    va_end(args);
}
