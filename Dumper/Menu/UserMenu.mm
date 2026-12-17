#include "UserMenu.h"
#include "../main.h"
#include "Console.h"
#include <thread>
#include <vector>
#include <mutex>
#include <string>

#include "Unreal/ObjectArray.h"
#include "Unreal/UnrealObjects.h"
#include "Generators/Generator.h"
#include "Menu/Logger.h"
#include "Utils.h"

// Forward declaration if StartDump isn't in main.h
void StartDump();

/*
 * NOTE: everything below runs on a worker thread, not the game thread.
 * If the game crashes when one of these buttons runs, the call needs to be
 * moved onto the game thread.
 */

// Initializes engine offsets/names once so classes and functions can be looked up.
static bool EnsureCore()
{
    static std::mutex Lock;
    static bool bCoreReady = false;

    std::lock_guard<std::mutex> Guard(Lock);
    if (!bCoreReady)
    {
        LogInfo("Initializing engine core first (a few seconds)...");
        Generator::InitEngineCore();
        bCoreReady = true;
    }
    return bCoreReady;
}

// Finds the first live (non-template) object whose class has the given name.
static UEObject FindLiveObjectOfClass(const char* ClassName)
{
    for (UEObject Obj : ObjectArray())
    {
        const void* Addr = Obj.GetAddress();
        if (!Addr || IsBadReadPtr(Addr))
            continue;

        if (Obj.GetName().rfind("Default__", 0) == 0)
            continue;

        UEClass Cls = Obj.GetClass();
        if (Cls && Cls.GetName() == ClassName)
            return Obj;
    }
    return UEObject();
}

/*
 * Option 2: asks the game whether it wants its debug menu created.
 * Calls KSDebugMenuManager.IsRequestInitDebugMenu() and logs the result. Read-only.
 */
static void CheckDebugMenuFlag()
{
    EnsureCore();

    UEClass Cls = ObjectArray::FindClassFast("KSDebugMenuManager");
    if (!Cls)
    {
        LogError("Debug flag: class KSDebugMenuManager not found");
        return;
    }

    UEFunction Fn = Cls.GetFunction("KSDebugMenuManager", "IsRequestInitDebugMenu");
    if (!Fn)
    {
        LogError("Debug flag: IsRequestInitDebugMenu not found");
        return;
    }

    struct { bool ReturnValue; } Params{};
    Cls.GetDefaultObject().ProcessEvent(Fn, &Params);

    LogInfo("IsRequestInitDebugMenu() = %s", Params.ReturnValue ? "TRUE" : "FALSE");

    // Also report whether a live debug menu manager exists.
    UEObject Live = FindLiveObjectOfClass("KSDebugMenuManager");
    LogInfo("Live KSDebugMenuManager instance: %s", Live ? "YES" : "NO");
}

/*
 * Tries to open the game's debug menu. In the object dump no live
 * KSDebugMenuManager existed, so this is expected to report "no instance".
 */
static void OpenGameDebugMenu()
{
    EnsureCore();

    UEObject Mgr = FindLiveObjectOfClass("KSDebugMenuManager");
    if (!Mgr)
    {
        LogError("Debug menu: no live KSDebugMenuManager instance (the game doesn't create it in this build)");
        return;
    }

    UEFunction OpenMenu = Mgr.GetClass().GetFunction("KSDebugMenuManager", "OpenDebugMenu");
    if (!OpenMenu)
    {
        LogError("Debug menu: OpenDebugMenu not found");
        return;
    }

    Mgr.ProcessEvent(OpenMenu, nullptr);
    LogSuccess("Debug menu: OpenDebugMenu called");
}

/*
 * Calls a function on the live KSCheatManager (owned by the player controller).
 * Pass BoolArg for functions that take one bool; leave null for no-argument ones.
 */
static void CallCheat(const char* FuncName, const bool* BoolArg = nullptr)
{
    EnsureCore();

    UEObject Mgr = FindLiveObjectOfClass("KSCheatManager");
    if (!Mgr)
    {
        LogError("Cheat manager: no live KSCheatManager (be in-game, past the title screen)");
        return;
    }

    UEFunction Fn = Mgr.GetClass().GetFunction("KSCheatManager", FuncName);
    if (!Fn)
    {
        LogError("Cheat manager: function %s not found", FuncName);
        return;
    }

    uint8_t Params[16] = {};
    if (BoolArg)
        Params[0] = *BoolArg ? 1 : 0;

    Mgr.ProcessEvent(Fn, Params);
    LogSuccess("Cheat manager: called %s", FuncName);
}

/*
 * Runs an Unreal console command through KismetSystemLibrary.ExecuteConsoleCommand.
 * Release builds strip many commands, so some will do nothing. Output of things
 * like "stat fps" draws on the game screen; text output goes to the engine log,
 * not this overlay.
 */
static void RunConsoleCommand(std::string Cmd)
{
    EnsureCore();

    if (Cmd.empty())
        return;

    UEClass Lib = ObjectArray::FindClassFast("KismetSystemLibrary");
    if (!Lib)
    {
        LogError("Console: KismetSystemLibrary not found");
        return;
    }

    UEFunction Fn = Lib.GetFunction("KismetSystemLibrary", "ExecuteConsoleCommand");
    if (!Fn)
    {
        LogError("Console: ExecuteConsoleCommand not found");
        return;
    }

    // Any live object that can resolve a world works as the context object.
    UEObject Context = FindLiveObjectOfClass("GameViewportClient");
    if (!Context)
    {
        LogError("Console: no live GameViewportClient (be in-game)");
        return;
    }

    // UE4 FString on iOS is UTF-16: { char16_t* Data; int32 Num; int32 Max; }
    std::u16string Wide(Cmd.begin(), Cmd.end());

    struct
    {
        void*     WorldContextObject; // 0x00
        char16_t* CommandData;        // 0x08
        int32_t   CommandNum;         // 0x10
        int32_t   CommandMax;         // 0x14
        void*     SpecificPlayer;     // 0x18
    } Params{};

    Params.WorldContextObject = Context.GetAddress();
    Params.CommandData = const_cast<char16_t*>(Wide.c_str());
    Params.CommandNum  = static_cast<int32_t>(Wide.size() + 1); // includes null terminator
    Params.CommandMax  = Params.CommandNum;
    Params.SpecificPlayer = nullptr;

    Lib.GetDefaultObject().ProcessEvent(Fn, &Params);
    LogSuccess("Console: ran \"%s\"", Cmd.c_str());
}

static void RunConsoleAsync(std::string Cmd)
{
    std::thread([Cmd]{ RunConsoleCommand(Cmd); }).detach();
}

static void RunAsync(void (*Fn)())
{
    std::thread(Fn).detach();
}

static void RunCheatAsync(const char* FuncName, bool bHasBool = false, bool BoolValue = false)
{
    std::thread([FuncName, bHasBool, BoolValue]{
        if (bHasBool)
            CallCheat(FuncName, &BoolValue);
        else
            CallCheat(FuncName);
    }).detach();
}

void UserMenu::RenderMenu()
{
    CGFloat screenWidth = ([UIApplication sharedApplication].windows[0].rootViewController.view.frame.size.width);
    CGFloat screenHeight = ([UIApplication sharedApplication].windows[0].rootViewController.view.frame.size.height);

    CGFloat windowWidth = 500;
    CGFloat windowHeight = 350;
    CGFloat xPos = screenWidth - windowWidth - 10.0;
    CGFloat yPos = 10.0;

    ImGui::SetNextWindowPos(ImVec2(xPos, yPos), ImGuiCond_FirstUseEver);
    ImGui::SetNextWindowSize(ImVec2(windowWidth, windowHeight), ImGuiCond_FirstUseEver);
    
    ImGui::StyleColorsClassic();

    if (ImGui::Begin("Dumper Console", NULL, ImGuiWindowFlags_NoCollapse))
    {
        // --- Top Bar (Buttons) ---
        if (ImGui::Button("Start Dump"))
        {
            // Run in a detached thread to prevent freezing the UI
            std::thread([]{
                StartDump();
            }).detach();
        }
        ImGui::SameLine();
        if (ImGui::Button("Copy to Clipboard")) {
            ImGui::LogToClipboard();
        }

        // --- Debug menu checks ---
        if (ImGui::Button("Check Debug Menu Flag"))
            RunAsync(CheckDebugMenuFlag);
        ImGui::SameLine();
        if (ImGui::Button("Open Debug Menu"))
            RunAsync(OpenGameDebugMenu);

        // --- Game cheat manager: display / quality-of-life commands only ---
        if (ImGui::CollapsingHeader("Game Cheat Manager (live)"))
        {
            if (ImGui::Button("Show Debug Info"))     RunCheatAsync("ShowDebugInfo");
            ImGui::SameLine();
            if (ImGui::Button("Hide Debug Info"))     RunCheatAsync("HideDebugInfo");

            if (ImGui::Button("Show Perf Info"))      RunCheatAsync("QPShowPerformanceInfo");
            ImGui::SameLine();
            if (ImGui::Button("Show Device Info"))    RunCheatAsync("QPShowDeviceInfo");

            if (ImGui::Button("Char Pos ON"))         RunCheatAsync("KSShowCharacterPos", true, true);
            ImGui::SameLine();
            if (ImGui::Button("Char Pos OFF"))        RunCheatAsync("KSShowCharacterPos", true, false);

            if (ImGui::Button("Skip Events ON"))      RunCheatAsync("KSEventSkipMode", true, true);
            ImGui::SameLine();
            if (ImGui::Button("Skip Events OFF"))     RunCheatAsync("KSEventSkipMode", true, false);
        }
        
        // --- Unreal console commands ---
        if (ImGui::CollapsingHeader("Unreal Console Command"))
        {
            static char CmdBuf[256] = "stat fps";
            ImGui::InputText("##cmd", CmdBuf, sizeof(CmdBuf));
            ImGui::SameLine();
            if (ImGui::Button("Run"))
                RunConsoleAsync(CmdBuf);

            if (ImGui::Button("stat fps"))   RunConsoleAsync("stat fps");
            ImGui::SameLine();
            if (ImGui::Button("stat unit"))  RunConsoleAsync("stat unit");
            ImGui::SameLine();
            if (ImGui::Button("stat none"))  RunConsoleAsync("stat none");
        }

        ImGui::Separator();

        Console::Get().Render();
    }
    ImGui::End();
}
