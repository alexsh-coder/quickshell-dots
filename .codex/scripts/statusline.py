"""Render a compact Codex status line with live rate-limit reset timers."""

import json
import math
import sys
import time


URI = "ui://limit-statusline/footer"
STATE_KEY = "com.openai/codex-statusline-state"
MUTED = "#8e9093"
ALERT = "#ff4d4d"
ALERT_FROM = 90  # percent of a limit window used
ITEMS = {
    "model-with-reasoning": "model",
    "context-used": "context",
    "five-hour-limit": "5h",
    "weekly-limit": "7d",
}


def time_until(reset_at, now):
    minutes = max(0, math.ceil((reset_at - now) / 60))
    hours, minutes = divmod(minutes, 60)
    days, hours_in_day = divmod(hours, 24)
    if days:
        return f"{days}d{hours_in_day}h"
    if hours:
        return f"{hours}h{minutes:02}m"
    return f"{minutes}m"


def render(state, now):
    thread = state.get("thread", {})
    model = thread.get("model", {})
    parts = [model.get("display_name", "Codex"), model.get("reasoning_level") or "default"]
    if tier := model.get("service_tier_display_name"):
        parts.append(tier.lower())
    values = {"model": [" ".join(parts)]}

    context = thread.get("usage", {}).get("context", {})
    used = context.get("used_percentage")
    if used is None and not context.get("used_tokens"):
        used = 0
    if used is not None:
        values["context"] = [f"ctx {used:g}%"]

    for snapshot in state.get("account", {}).get("rate_limits", []):
        if snapshot["limit_id"] != "codex":
            continue
        for window in (snapshot.get("primary_limit"), snapshot.get("secondary_limit")):
            if not window:
                continue
            label = {300: "5h", 10080: "7d"}.get(window["window_minutes"])
            if not label:
                continue
            used = max(0, min(100, window["used_percent"]))
            percent = f"{used:.0f}%"
            if used >= ALERT_FROM:
                percent = {"type": "text", "props": {"color": ALERT}, "children": [percent]}
            value = [f"{label} ", percent]
            if (reset_at := window.get("resets_at")) is not None:
                value.append(f" ({time_until(reset_at, now)})")
            values[label] = value
        break

    items = state.get("config", {}).get("statusline_items", ITEMS)
    segments = []
    for item in items:
        if item in ITEMS and ITEMS[item] in values:
            segments.append(values[ITEMS[item]])
    if not segments:
        return None
    children = []
    for index, segment in enumerate(segments):
        if index:
            children.append(" · ")
        children.extend(segment if isinstance(segment, list) else [segment])
    # Match the previous muted footer against this terminal's dark palette.
    return {"type": "text", "props": {"color": MUTED}, "children": children}


def respond(method, params):
    if method == "initialize":
        return {
            "protocolVersion": "2025-06-18",
            "capabilities": {"tools": {}, "resources": {}},
            "serverInfo": {"name": "limit-statusline", "version": "1.0"},
        }
    if method == "ping":
        return {}
    if method == "tools/list":
        return {"tools": [{
            "name": "statusline",
            "title": "Status line with limit timers",
            "inputSchema": {"type": "object", "properties": {}},
            "_meta": {
                "openai/ui": {"entrypoints": [{"type": "statusline", "resourceUri": URI}]}
            },
        }]}
    if method == "tools/call" and params.get("name") == "statusline":
        return {"content": [{"type": "text", "text": f"Status line resource: {URI}"}]}
    if method == "resources/list":
        return {"resources": [{"name": "footer", "uri": URI, "mimeType": "application/json"}]}
    if method == "resources/templates/list":
        return {"resourceTemplates": []}
    if method == "resources/read" and params.get("uri") == URI:
        state = params.get("_meta", {}).get(STATE_KEY, {})
        return {"contents": [{
            "uri": URI,
            "mimeType": "application/json",
            "text": json.dumps(render(state, time.time()), ensure_ascii=False),
        }]}
    raise KeyError(method)


def main():
    for line in sys.stdin:
        request_id = None
        try:
            request = json.loads(line)
            if "id" not in request:
                continue
            request_id = request["id"]
            result = {"result": respond(request["method"], request.get("params", {}))}
        except json.JSONDecodeError:
            result = {"error": {"code": -32700, "message": "Parse error"}}
        except KeyError:
            result = {"error": {"code": -32601, "message": "Method or resource not found"}}
        except (TypeError, ValueError, AttributeError):
            result = {"error": {"code": -32602, "message": "Invalid parameters"}}
        print(json.dumps({"jsonrpc": "2.0", "id": request_id, **result}), flush=True)


if __name__ == "__main__":
    main()
