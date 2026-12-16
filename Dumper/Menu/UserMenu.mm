#include "UserMenu.h"
#include "../main.h"
#include "Console.h"
#include <thread>
#include <vector>

#include "Unreal/ObjectArray.h"
#include "Unreal/UnrealObjects.h"
#include "Generators/Generator.h"
#include "Menu/Logger.h"

// Forward declaration if StartDump isn't in main.h
void StartDump();

/*
 * Opens the game's own built-in debug menu (Kingship.KSDebugMenuManager).
 *   1. GetInstance()   - static function, called on the class default object
 *   2. OpenDebugMenu() - called on the instance GetInstance returned
 *
 * NOTE: this runs on a worker thread, not the game thread. If the game crashes
 * when this runs, the call needs to be moved onto the game thread.
 */
static void OpenGameDebugMenu()
{
    static bool bCoreReady = false;

    if (!bCoreReady)
    {
        LogInfo("Debug menu: initializing engine core first...");
        Generator::InitEngineCore();
        bCoreReady = true;
    }

    UEClass Cls = ObjectArray::FindClassFast("KSDebugMenuManager");
    if (!Cls)
    {
        LogError("Debug menu: class KSDebugMenuManager not found");
        return;
    }

    UEFunction GetInstance = Cls.GetFunction("KSDebugMenuManager", "GetInstance");
    UEFunction OpenMenu    = Cls.GetFunction("KSDebugMenuManager", "OpenDebugMenu");

    if (!GetInstance || !OpenMenu)
    {
        LogError("Debug menu: GetInstance/OpenDebugMenu function not found");
        return;
    }

    struct { void* ReturnValue; } Params{};
    Cls.GetDefaultObject().ProcessEvent(GetInstance, &Params);

    if (!Params.ReturnValue)
    {
        LogError("Debug menu: no KSDebugMenuManager instance exists yet (try again in-game, past the title screen)");
        return;
    }

    LogInfo("Debug menu: manager instance at 0x%p", Params.ReturnValue);

    UEObject Manager(Params.ReturnValue);
    Manager.ProcessEvent(OpenMenu, nullptr);

    LogSuccess("Debug menu: OpenDebugMenu called");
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

        if (ImGui::Button("Open Game Debug Menu"))
        {
            std::thread([]{
                OpenGameDebugMenu();
            }).detach();
        }
        
        ImGui::Separator();

        Console::Get().Render();
    }
    ImGui::End();
}
