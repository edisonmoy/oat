#!/usr/bin/env python3
"""End-to-end test of `oatctl push`: Markdown folder, Slack, webhook and Notion.

Runs a local HTTP server that records requests and answers like each service,
seeds a demo database, pushes a meeting to every target and checks what arrived.

    python3 scripts/e2e_outputs.py --bin Packages/OatCore/.build/debug
"""
import argparse, json, os, subprocess, sys, tempfile, threading
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

requests = []
failures = []


def check(cond, label):
    print(("  ok   " if cond else "  FAIL ") + label)
    if not cond:
        failures.append(label)


class Handler(BaseHTTPRequestHandler):
    def log_message(self, *a):
        pass

    def _body(self):
        n = int(self.headers.get("Content-Length") or 0)
        raw = self.rfile.read(n) if n else b""
        try:
            return json.loads(raw) if raw else None
        except ValueError:
            return raw.decode()

    def _reply(self, code, obj=None, text=None):
        data = text.encode() if text is not None else json.dumps(obj or {}).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json" if text is None else "text/plain")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def handle_any(self, method):
        body = self._body()
        requests.append({"method": method, "path": self.path, "headers": dict(self.headers), "body": body})
        p = self.path
        if p.startswith("/slack/fail"):
            return self._reply(500, text="invalid_payload")
        if p.startswith("/slack"):
            return self._reply(200, text="ok")
        if p.startswith("/hook"):
            if self.headers.get("Authorization") != "Bearer hooktoken":
                return self._reply(401, {"error": "unauthorized"})
            return self._reply(200, {"received": True})
        if p.startswith("/notion/v1/databases/"):
            # Pretend the parent is a page, not a database.
            return self._reply(404, {"object": "error", "code": "object_not_found"})
        if p == "/notion/v1/pages" and method == "POST":
            if self.headers.get("Authorization") != "Bearer secret_notion" or not self.headers.get("Notion-Version"):
                return self._reply(401, {"object": "error"})
            return self._reply(200, {"object": "page", "id": "page-123", "url": "https://www.notion.so/page-123"})
        if p.startswith("/notion/v1/blocks/") and method == "PATCH":
            return self._reply(200, {"object": "list", "results": []})
        self._reply(404, {"error": "unknown " + p})

    def do_GET(self):
        self.handle_any("GET")

    def do_POST(self):
        self.handle_any("POST")

    def do_PATCH(self):
        self.handle_any("PATCH")

    def do_PUT(self):
        self.handle_any("PUT")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--bin", required=True)
    args = ap.parse_args()
    server = ThreadingHTTPServer(("127.0.0.1", 0), Handler)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    base = f"http://127.0.0.1:{server.server_port}"

    home = tempfile.mkdtemp(prefix="oat-out-")
    env = {**os.environ, "OAT_HOME": home, "NOTION_TOKEN": "secret_notion"}
    oatctl = os.path.join(args.bin, "oatctl")

    def run(*a):
        return subprocess.run([oatctl, *a], env=env, capture_output=True, text=True)

    run("seed-demo")
    out_dir = os.path.join(home, "notes-out")
    r = run("push", "1", "--markdown", out_dir, "--slack", f"{base}/slack/T/B/X",
            "--webhook", f"{base}/hook", "--token", "hooktoken",
            "--notion", "https://www.notion.so/My-Meetings-0123456789abcdef0123456789abcdef?pvs=4#ab12",
            "--notion-api", f"{base}/notion")
    print(r.stdout + r.stderr)
    check(r.returncode == 0, "push to all four targets succeeds")

    files = os.listdir(out_dir) if os.path.isdir(out_dir) else []
    check(len(files) == 1 and files[0].endswith(".md"), f"one Markdown file written ({files})")
    if files:
        md = open(os.path.join(out_dir, files[0])).read()
        check(md.startswith("---\n") and "oat_uid:" in md, "Markdown has front matter with oat_uid")
        check("security questionnaire" in md and "**Them** [00:58]" in md, "Markdown has notes and transcript")

    slack = [q for q in requests if q["path"].startswith("/slack")]
    check(len(slack) == 1 and isinstance(slack[0]["body"], dict) and "text" in slack[0]["body"], "Slack gets one JSON message")
    if slack:
        text = slack[0]["body"]["text"]
        check("*[Demo] Acme discovery call*" in text and len(text) <= 3600, "Slack text is mrkdwn, titled and capped")

    hook = [q for q in requests if q["path"] == "/hook"]
    check(len(hook) == 1 and hook[0]["body"]["event"] == "meeting.ready", "webhook gets meeting.ready")
    if hook:
        check(hook[0]["headers"].get("X-Oat-Event") == "meeting.ready", "webhook has X-Oat-Event header")
        check(hook[0]["body"]["meeting"]["title"] == "[Demo] Acme discovery call" and hook[0]["body"]["markdown"], "webhook payload has snapshot and markdown")

    pages = [q for q in requests if q["path"] == "/notion/v1/pages"]
    check(len(pages) == 1, "Notion page created once")
    if pages:
        body = pages[0]["body"]
        check(body["parent"] == {"page_id": "01234567-89ab-cdef-0123-456789abcdef"}, "Notion parent id extracted from URL")
        check(0 < len(body["children"]) <= 100, "Notion first batch within 100 blocks")
        appended = [q for q in requests if q["path"] == "/notion/v1/blocks/page-123/children"]
        total = len(body["children"]) + sum(len(q["body"]["children"]) for q in appended)
        check(total > 0, f"Notion blocks sent: {total}")
    check("https://www.notion.so/page-123" in r.stdout, "Notion URL reported back")

    # Re-push replaces the Markdown file rather than duplicating it.
    run("push", "1", "--markdown", out_dir)
    check(len(os.listdir(out_dir)) == 1, "re-push replaces the Markdown file")

    # Failures are reported and logged, exit code 1.
    r = run("push", "1", "--slack", f"{base}/slack/fail")
    check(r.returncode == 1 and "failed" in r.stdout and "500" in r.stdout, f"Slack failure surfaces ({r.stdout.strip()})")
    r = run("push", "1", "--webhook", f"{base}/hook", "--token", "wrong")
    check(r.returncode == 1 and "401" in r.stdout, "webhook auth failure surfaces")

    server.shutdown()
    print()
    if failures:
        print(f"{len(failures)} check(s) failed")
        sys.exit(1)
    print("all checks passed")


main()
