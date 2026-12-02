// Posts "cursorshape>>NAME" on Hyprland's event socket whenever the cursor shape changes,
// "cursorshape>>" when a client draws its own cursor, and "cursorclick>>1"/"0" on button press/release.
// With `hyprctl cursorpop 1` a press also plays the theme's pop_<shape> cursor (Rice-Fluent has them)
// Rice-Fluent also uses return_<shape> to animate back to the dot.
#define WLR_USE_UNSTABLE
#include <cstdlib>
#include <string_view>
#include <hyprland/src/plugins/PluginAPI.hpp>
#if __has_include(<hyprland/src/ipc/s1/S1.hpp>)
#include <hyprland/src/ipc/s1/S1.hpp>
#include <hyprland/src/ipc/s2/S2.hpp>
#else
#include <hyprland/src/managers/EventManager.hpp>
#endif
#include <hyprland/src/event/EventBus.hpp>
#include <hyprland/src/pointer/cursor/CursorManager.hpp>
#include <hyprland/src/Compositor.hpp>

using Pointer::Cursor::CCursorManager;

static HANDLE        handle;
static CFunctionHook* nameHook;
static CFunctionHook* surfaceHook;
static CFunctionHook* themeHook;
static std::string    last = "-";
static CHyprSignalListener clickListener;
static CCursorManager*     manager;
static bool                popOn;
static bool                fluent;
// Back to the plain pointer waits a moment, so brushing past a link's edge doesn't flicker
static constexpr int       SETTLE = 70;
static wl_event_source*    settleTimer;
static std::string         pending;
static wl_event_source*    returnTimer;
static std::string         returnTarget;

// Keep the last XCursor frame up for a frame before restoring the ordinary cursor name.
static constexpr int       RETURN_DURATION = 8 * 16;

static void postEvent(const std::string& event, const std::string& data) {
#if __has_include(<hyprland/src/ipc/s2/S2.hpp>)
    IPC::Socket2::sock()->postEvent({event, data});
#else
    g_pEventManager->postEvent({event, data});
#endif
}

static void post(const std::string& name) {
    if (name == last)
        return;
    last = name;
    postEvent("cursorshape", name);
}

using NameFn    = void (*)(CCursorManager*, const std::string&);
using SurfaceFn = void (*)(CCursorManager*, SP<Desktop::View::CWLSurface>, const Vector2D&);
using ThemeFn   = bool (*)(CCursorManager*, const std::string&, int);

static bool plain(const std::string& name) {
    return name == "left_ptr" || name == "default" || name == "arrow" || name == "top_left_arrow";
}

static int finishReturn(void*) {
    if (!returnTarget.empty()) {
        ((NameFn)nameHook->m_original)(manager, returnTarget);
        post(returnTarget);
        returnTarget.clear();
    }
    return 0;
}

static int settle(void*) {
    if (!pending.empty() && manager) {
        if (fluent) {
            ((NameFn)nameHook->m_original)(manager, "return_" + last);
            returnTarget = pending;
            wl_event_source_timer_update(returnTimer, RETURN_DURATION);
        } else {
            ((NameFn)nameHook->m_original)(manager, pending);
            post(pending);
        }
    }
    pending.clear();
    return 0;
}

static void onName(CCursorManager* self, const std::string& name) {
    manager = self;
    if (!returnTarget.empty()) {
        if (plain(name)) {
            returnTarget = name;
            return;
        }
        wl_event_source_timer_update(returnTimer, 0);
        // A monitor scale update can ask to restore the transition by its internal name.
        if (name.starts_with("return_")) {
            finishReturn(nullptr);
            return;
        }
        returnTarget.clear();
    }
    if (plain(name) && !plain(last) && !last.empty() && last != "-") {
        if (pending.empty())
            wl_event_source_timer_update(settleTimer, SETTLE);
        pending = name;
        return;
    }
    // Back on the same shape before it settled: nothing changed on screen
    const bool resumed = !pending.empty() && name == last;
    pending.clear();
    wl_event_source_timer_update(settleTimer, 0);
    if (resumed)
        return;
    ((NameFn)nameHook->m_original)(self, name);
    post(name);
}

static void onSurface(CCursorManager* self, SP<Desktop::View::CWLSurface> surf, const Vector2D& hotspot) {
    pending.clear();
    returnTarget.clear();
    wl_event_source_timer_update(settleTimer, 0);
    wl_event_source_timer_update(returnTimer, 0);
    ((SurfaceFn)surfaceHook->m_original)(self, surf, hotspot);
    post("");
}

static bool isFluent(std::string_view name) {
    return name == "Rice-Fluent" || (name.starts_with("Tinted-") &&
        (name.ends_with("-Rice-Fluent-v2") || name.ends_with("-Rice-Fluent-v3")));
}

static bool onTheme(CCursorManager* self, const std::string& name, int size) {
    if (!pending.empty()) {
        returnTarget = std::move(pending);
        pending.clear();
        wl_event_source_timer_update(settleTimer, 0);
    }
    wl_event_source_timer_update(returnTimer, 0);
    finishReturn(nullptr);
    fluent = isFluent(name);
    return ((ThemeFn)themeHook->m_original)(self, name, size);
}

static CFunctionHook* hook(const std::string& name, void* fn) {
    for (auto& m : HyprlandAPI::findFunctionsByName(handle, name))
        if (m.demangled.contains("CCursorManager::" + name)) {
            auto h = HyprlandAPI::createFunctionHook(handle, m.address, fn);
            if (h && h->hook())
                return h;
        }
    throw std::runtime_error("cursorshape: could not hook " + name);
}

APICALL EXPORT std::string PLUGIN_API_VERSION() {
    return HYPRLAND_API_VERSION;
}

APICALL EXPORT PLUGIN_DESCRIPTION_INFO PLUGIN_INIT(HANDLE h) {
    handle = h;
    if (std::string{__hyprland_api_get_hash()} != std::string{__hyprland_api_get_client_hash()})
        throw std::runtime_error("cursorshape: built for another Hyprland, rebuild it");
    if (const auto* theme = std::getenv("XCURSOR_THEME"))
        fluent = isFluent(theme);
    nameHook    = hook("setCursorFromName", (void*)&onName);
    surfaceHook = hook("setCursorSurface", (void*)&onSurface);
    themeHook   = hook("changeTheme", (void*)&onTheme);
    settleTimer = wl_event_loop_add_timer(g_pCompositor->m_wlEventLoop, settle, nullptr);
    returnTimer = wl_event_loop_add_timer(g_pCompositor->m_wlEventLoop, finishReturn, nullptr);
    clickListener = Event::bus()->m_events.input.mouse.button.listen([](IPointer::SButtonEvent e, Event::SCallbackInfo&) {
        const bool down = e.state == WL_POINTER_BUTTON_STATE_PRESSED;
        postEvent("cursorclick", down ? "1" : "0");
        // Straight to the original: the pop isn't a shape change of its own
        if (down && popOn && manager && !last.empty() && last != "-") {
            wl_event_source_timer_update(returnTimer, 0);
            finishReturn(nullptr);
            ((NameFn)nameHook->m_original)(manager, "pop_" + last);
        }
    });
#if __has_include(<hyprland/src/ipc/s1/S1.hpp>)
    HyprlandAPI::registerHyprCtlCommand(handle, {"cursorpop", IPC::Socket1::COMMAND_MATCH_PREFIX, [](const IPC::Socket1::SRequest& req) {
        popOn = req.command.ends_with("1");
        return IPC::Socket1::SResponse{"ok"};
    }});
#else
    HyprlandAPI::registerHyprCtlCommand(handle, {"cursorpop", false, [](eHyprCtlOutputFormat, const std::string& command) {
        popOn = command.ends_with("1");
        return "ok";
    }});
#endif
    return {"cursorshape", "Cursor shape IPC events and Rice-Fluent transitions", "rice", "1.1"};
}

APICALL EXPORT void PLUGIN_EXIT() {
    clickListener.reset();
    finishReturn(nullptr);
    wl_event_source_remove(returnTimer);
    wl_event_source_remove(settleTimer);
}
