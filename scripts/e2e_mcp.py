#!/usr/bin/env python3
"""End-to-end test of Oat's MCP server with the official Python MCP client.

Seeds a fresh database with oatctl, then talks to the server the way Claude
Code or Claude Desktop does: over stdio (oat-mcp), or over Streamable HTTP
(the cloud service) with --http URL --token T.

    pip install mcp
    python3 scripts/e2e_mcp.py --bin Packages/OatCore/.build/debug
    python3 scripts/e2e_mcp.py --http http://127.0.0.1:8787/mcp --token T --no-recordings
"""
import argparse
import asyncio
import json
import os
import subprocess
import sys
import tempfile
from contextlib import asynccontextmanager

from mcp import ClientSession, StdioServerParameters
from mcp.client.stdio import stdio_client

failures = []


def check(cond, label):
    print(("  ok   " if cond else "  FAIL ") + label)
    if not cond:
        failures.append(label)


def data(result):
    """Structured content of a tool result (falls back to the last JSON text block)."""
    if getattr(result, "structured_content", None) is not None:
        return result.structured_content
    for block in reversed(result.content):
        try:
            return json.loads(block.text)
        except Exception:
            continue
    return None


def text(result):
    return "\n".join(getattr(b, "text", "") for b in result.content)


async def run(session, recordings=True):
    tools = await session.list_tools()
    names = sorted(t.name for t in tools.tools)
    print("tools:", ", ".join(names))
    check({"list_meetings", "get_meeting", "get_transcript", "search_meetings", "get_recording",
           "list_folders", "list_people", "list_companies", "get_insights", "list_action_items"} <= set(names),
          "all ten tools are listed")
    check(all(t.annotations and t.annotations.read_only_hint for t in tools.tools), "every tool is marked read-only")

    r = await session.call_tool("list_meetings", {"limit": 10})
    meetings = data(r)["meetings"]
    check(len(meetings) == 4, f"list_meetings returns the 4 demo meetings (got {len(meetings)})")
    check(meetings[0]["title"] == "[Demo] Team standup", "newest first")
    by_title = {m["title"]: m for m in meetings}
    acme = by_title["[Demo] Acme discovery call"]
    pricing = by_title["[Demo] Acme pricing review"]
    check(acme["has_transcript"] and acme["has_enhanced_notes"], "flags show transcript + notes")
    check([a["name"] for a in acme["attendees"]] == ["Dana Whitfield", "Raj Patel"], "attendees included")

    r = await session.call_tool("list_meetings", {"company": "acme-demo.com"})
    check(len(data(r)["meetings"]) == 2, "filter by company")
    r = await session.call_tool("list_meetings", {"folder": "Team"})
    check(len(data(r)["meetings"]) == 2, "filter by folder name")
    r = await session.call_tool("list_meetings", {"folder": "Nope"})
    check(r.is_error and "Folders:" in text(r), "unknown folder is a readable tool error")
    r = await session.call_tool("list_meetings", {"sentiment_below": -0.1})
    check([m["title"] for m in data(r)["meetings"]] == ["[Demo] Acme pricing review"], "filter by negative sentiment")
    r = await session.call_tool("list_meetings", {"has_open_action_items": True})
    check(len(data(r)["meetings"]) == 4, "filter by open action items")
    r = await session.call_tool("list_meetings", {"from": "2000-01-01", "to": "2000-01-02"})
    check(data(r)["meetings"] == [], "date range filter")
    r = await session.call_tool("list_meetings", {"from": "last tuesday"})
    check(r.is_error, "bad date is a tool error")

    r = await session.call_tool("get_meeting", {"id": acme["id"]})
    detail = data(r)
    check("security questionnaire" in detail["enhanced_notes"], "get_meeting returns enhanced notes")
    check("CRM sync" in detail["raw_notes"], "get_meeting returns raw notes")
    owners = [i.get("owner") for i in detail["insight"]["action_items"]]
    check("Dana" in owners, "insight action items have owners")
    r = await session.call_tool("get_meeting", {"id": acme["uid"]})
    check(not r.is_error and data(r)["summary"]["id"] == acme["id"], "get_meeting accepts the uid")
    r = await session.call_tool("get_meeting", {"id": 99999})
    check(r.is_error, "missing meeting is a tool error")

    r = await session.call_tool("get_transcript", {"id": acme["id"]})
    t = text(r)
    check("[00:02] Me: Thanks for making time" in t, "transcript has [mm:ss] Me: lines")
    check("Them: Sure. We have about forty reps" in t, "transcript has Them: lines")
    r = await session.call_tool("get_transcript", {"id": acme["id"], "speaker": "me", "format": "segments"})
    segs = data(r)["segments"]
    check(segs and all(s["speaker"] == "me" for s in segs), "speaker filter + segments format")
    r = await session.call_tool("get_transcript", {"id": acme["id"], "max_chars": 300, "format": "text"})
    page1 = data(r)
    check(page1["truncated"] and page1["next_from_seconds"], "long transcript pages")
    r2 = await session.call_tool("get_transcript", {"id": acme["id"], "from_seconds": page1["next_from_seconds"]})
    check(not data(r2)["truncated"] and "pilot pricing" in text(r2), "second page continues where the first stopped")

    r = await session.call_tool("search_meetings", {"query": "security questionnaire"})
    res = data(r)["results"]
    check(res and res[0]["title"] == "[Demo] Acme discovery call", "keyword search finds the meeting")
    check(any("**security**" in m["snippet"].lower() or "**questionnaire**" in m["snippet"].lower() for m in res[0]["matches"]), "snippets highlight hits")
    check(any(m["source"] == "transcript" and m["at_seconds"] == 58 for m in res[0]["matches"]), "transcript hit has a timestamp")
    r = await session.call_tool("search_meetings", {"query": "zzqx nothing"})
    check(data(r)["results"] == [], "no-match search is empty, not an error")
    r = await session.call_tool("search_meetings", {"query": ""})
    check(r.is_error, "empty query is a tool error")

    r = await session.call_tool("get_recording", {"id": acme["id"]})
    if recordings:
        rec = data(r)["recordings"][0]
        check(len(rec["tracks"]) == 2 and all(tr["exists"] for tr in rec["tracks"]), "get_recording points at real files")
        check({tr["speaker"] for tr in rec["tracks"]} == {"me", "them"}, "mic = me, system = them")
    else:
        check(r.is_error and "Mac" in text(r), "recordings are refused off-device")

    r = await session.call_tool("list_folders", {})
    check(sorted(f["name"] for f in data(r)["folders"]) == ["Sales", "Team"], "list_folders")
    r = await session.call_tool("list_people", {})
    people = data(r)["people"]
    check(people[0]["name"] in ("Dana Whitfield", "Sam Ortiz") and people[0]["meeting_count"] == 2, "list_people ranks by meetings")
    r = await session.call_tool("list_companies", {})
    companies = data(r)["companies"]
    check(sorted(c["domain"] for c in companies) == ["acme-demo.com", "oat-demo.dev"] and companies[0]["people"], f"list_companies ({companies})")

    r = await session.call_tool("get_insights", {"id": pricing["id"]})
    ins = data(r)
    check(ins["sentiment_label"] == "negative", f"pricing call reads negative (got {ins['sentiment_label']} {ins['sentiment']})")
    check(ins["talk_time_them_seconds"] > ins["talk_time_me_seconds"], "talk time split")
    r = await session.call_tool("list_action_items", {"owner": "me"})
    items = data(r)["action_items"]
    check(len(items) >= 3 and all("me" in (i["owner"] or "").lower() for i in items), "list_action_items by owner")
    r = await session.call_tool("list_action_items", {"include_done": True})
    check(any(i["done"] for i in data(r)["action_items"]), "include_done shows completed items")

    r = await session.call_tool("does_not_exist", {})
    check(r.is_error, "unknown tool is a tool error")

    res = await session.list_resources()
    check(len(res.resources) == 4 and res.resources[0].uri.startswith("oat://meetings/"), "resources list meetings")
    templates = await session.list_resource_templates()
    check(len(templates.resource_templates) == 3, "three resource templates")
    rr = await session.read_resource(f"oat://meetings/{acme['id']}")
    body = rr.contents[0].text
    check(body.startswith("# [Demo] Acme discovery call") and "## Transcript" in body, "meeting resource is Markdown")
    rr = await session.read_resource(f"oat://meetings/{acme['id']}/transcript")
    check(rr.contents[0].text.startswith("[00:02] Me:"), "transcript resource")

    prompts = await session.list_prompts()
    check(sorted(p.name for p in prompts.prompts) == ["prep_for_meeting", "summarize_meeting", "weekly_review"], "three prompts")
    p = await session.get_prompt("prep_for_meeting", {"person": "dana"})
    msg = p.messages[0].content.text
    check("Acme discovery call" in msg and "Acme pricing review" in msg, "prep_for_meeting lists past meetings with the person")
    p = await session.get_prompt("summarize_meeting", {"id": str(acme["id"])})
    check("security questionnaire" in p.messages[0].content.text, "summarize_meeting embeds the meeting")


@asynccontextmanager
async def http_session(url, token):
    from mcp.client.streamable_http import streamable_http_client, create_mcp_http_client
    headers = {"Authorization": f"Bearer {token}"} if token else None
    async with create_mcp_http_client(headers=headers) as http:
        async with streamable_http_client(url, http_client=http) as streams:
            read, write = streams[0], streams[1]
            async with ClientSession(read, write) as session:
                init = await session.initialize()
                check(init.server_info.name == "oat", "server identifies as oat")
                yield session


async def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--bin", help="directory holding oat-mcp and oatctl")
    ap.add_argument("--http", help="Streamable HTTP MCP endpoint to test instead of stdio")
    ap.add_argument("--token")
    ap.add_argument("--no-recordings", action="store_true")
    args = ap.parse_args()

    if args.http:
        async with http_session(args.http, args.token) as session:
            await run(session, recordings=not args.no_recordings)
    else:
        home = tempfile.mkdtemp(prefix="oat-e2e-")
        env = {**os.environ, "OAT_HOME": home}
        oatctl = os.path.join(args.bin, "oatctl")
        print(subprocess.run([oatctl, "seed-demo"], env=env, check=True, capture_output=True, text=True).stdout.strip())
        params = StdioServerParameters(command=os.path.join(args.bin, "oat-mcp"), args=[], env=env)
        async with stdio_client(params) as (read, write):
            async with ClientSession(read, write) as session:
                init = await session.initialize()
                check(init.server_info.name == "oat", "server identifies as oat")
                check("Me" in (init.instructions or ""), "server sends usage instructions")
                await run(session, recordings=not args.no_recordings)

    print()
    if failures:
        print(f"{len(failures)} check(s) failed")
        sys.exit(1)
    print("all checks passed")


asyncio.run(main())
