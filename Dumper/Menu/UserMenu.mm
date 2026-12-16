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
        
        ImGui::Separator();

        Console::Get().Render();
    }
    ImGui::End();
}
