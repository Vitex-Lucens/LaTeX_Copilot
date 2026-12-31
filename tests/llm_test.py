#!/usr/bin/env python3
"""
Tests for other LLMs and for choosing the compiler. A small stand-in service on this computer plays the LLM, so no
account or internet is needed (except for Tectonic, which is only tested if it's installed):

    python tests/llm_test.py
"""

import json
import os
import shutil
import sys
import tempfile
import threading
import time
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
sys.path.insert(0, str(ROOT))
from latex_copilot import app, llm, texsafety  # noqa: E402

DOC = "\\documentclass{article}\n\\begin{document}\nHello wrold.\n\\end{document}\n"
PNG = bytes.fromhex("89504e470d0a1a0a0000000d49484452000000010000000108060000001f15c4890000000d49444154789c6360f8cfc000"
                    "00030101 00c9fe92ef0000000049454e44ae426082".replace(" ", ""))
KEY = "sk-test-0123456789"


class Service(BaseHTTPRequestHandler):
    script: list = []        # what to answer, in order: (status, chunks) or a function of the request
    seen: list = []

    def log_message(self, *a):
        pass

    def do_GET(self):
        if self.path == "/moved/models":
            self.send_response(302)
            self.send_header("Location", "/v1/models")
            self.end_headers()
            return
        ok = self.headers.get("Authorization") == f"Bearer {KEY}"
        self.reply(200 if ok else 401, {"data": [{"id": "small"}, {"id": "models/big"}]} if ok
                   else {"error": {"message": f"bad key {self.headers.get('Authorization')}"}})

    def reply(self, status, data):
        body = json.dumps(data).encode()
        self.send_response(status)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(body)))
        self.end_headers()
        self.wfile.write(body)

    def do_POST(self):
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        Service.seen.append(body)
        step = Service.script.pop(0)
        if callable(step):
            step = step(body)
        if step == "hang":
            time.sleep(8)
            return
        status, chunks = step
        if status != 200 or isinstance(chunks, dict):
            return self.reply(status, chunks)
        self.send_response(200)
        self.send_header("Content-Type", "text/event-stream")
        self.end_headers()
        for c in chunks:
            self.wfile.write(f"data: {json.dumps(c)}\n\n".encode())
        self.wfile.write(b"data: [DONE]\n\n")


def say(*parts):
    return 200, [{"choices": [{"delta": {"content": p}}]} for p in parts] + [
        {"choices": [], "usage": {"prompt_tokens": 1000, "completion_tokens": 20}}]


def call(name, n=0, **args):
    """A tool call, its arguments streamed in pieces."""
    a = json.dumps(args)
    half = len(a) // 2
    return 200, [
        {"choices": [{"delta": {"tool_calls": [{"index": n, "id": f"c{n}", "extra_content": {"sig": "s"},
                                                "function": {"name": name, "arguments": a[:half]}}]}}]},
        {"choices": [{"delta": {"tool_calls": [{"index": n, "function": {"arguments": a[half:]}}]}}]}]


def step(msg):
    print(f"\n--- {msg}", flush=True)


def refuses(fn, text=""):
    try:
        fn()
    except (ValueError, llm.LlmError) as e:
        assert text in str(e), e
        return str(e)
    raise AssertionError(f"not refused ({text})")


def main():
    tmp = Path(tempfile.mkdtemp(prefix="latex-copilot-llm-"))
    app.CACHE = tmp / "cache"
    app.CACHE.mkdir()
    app.LOG_PATH, app.TRUST_FILE, app.LLM_FILE = app.CACHE / "server.log", app.CACHE / "trust.json", app.CACHE / "llm.json"
    proj = tmp / "my project"
    proj.mkdir()
    (proj / "main.tex").write_text(DOC, encoding="utf-8")
    (proj / "pic.png").write_bytes(PNG)
    (proj / ".env").write_text("HIDDEN", encoding="utf-8")
    (tmp / "secret.tex").write_text("SECRET", encoding="utf-8")
    app.S = app.State(proj, proj / "main.tex", "pdf", None)
    server = ThreadingHTTPServer(("127.0.0.1", 0), Service)
    threading.Thread(target=server.serve_forever, daemon=True).start()
    base = f"http://127.0.0.1:{server.server_address[1]}"

    step("services: addresses, keys, redirects")
    refuses(lambda: llm.clean_url("http://example.com/v1"), "https")
    refuses(lambda: llm.clean_url("file:///etc/passwd"))
    refuses(lambda: llm.clean_url("https://user:pw@example.com/v1"))
    assert llm.clean_url("https://api.example.com/v1/chat/completions/ ") == "https://api.example.com/v1"
    svc = llm.save_service(app.LLM_FILE, {"name": "Test", "url": base + "/v1", "key": KEY, "models": ["small", "a:b/c"]})
    if os.name == "posix":
        assert app.LLM_FILE.stat().st_mode & 0o077 == 0, "others can read the keys"
    assert KEY not in json.dumps(llm.public(svc))
    again = llm.save_service(app.LLM_FILE, {"id": svc["id"], "name": "Test", "url": base + "/v1", "models": ["small", "a:b/c"]})
    assert again["key"] == KEY
    refuses(lambda: llm.save_service(app.LLM_FILE, {"id": svc["id"], "url": "https://elsewhere.example/v1", "models": ["x"]}), "key")
    assert llm.list_models(svc) == ["big", "small"]
    assert KEY not in refuses(lambda: llm.list_models({**svc, "key": KEY + "x"}), "401")
    refuses(lambda: llm.list_models({**svc, "url": base + "/moved"}), "redirects")
    small = f"svc:{svc['id']}:small"
    assert llm.find(app.LLM_FILE, f"svc:{svc['id']}:a:b/c")[1] == "a:b/c"
    assert llm.find(app.LLM_FILE, f"svc:{svc['id']}:nope") is None

    step("models are picked for people who don't know their names")
    url = {p["id"]: p["url"] for p in llm.PRESETS}
    assert llm.suggest_models(url["openai"], ["gpt-4o", "gpt-5", "gpt-5.1", "gpt-5.1-2025-11-13", "gpt-5.1-mini", "gpt-image-1",
                                              "text-embedding-3-large", "whisper-1"]) == ["gpt-5.1", "gpt-5.1-mini", "gpt-4o"]
    assert llm.suggest_models(url["anthropic"], ["claude-sonnet-4-20250514", "claude-sonnet-4-5-20250929",
                                                 "claude-opus-4-1-20250805"]) == ["claude-sonnet-4-5-20250929", "claude-opus-4-1-20250805"]
    assert llm.suggest_models(url["gemini"], ["gemini-2.5-pro-preview-06-05", "gemini-2.5-pro", "gemini-2.0-flash",
                                              "text-embedding-004"]) == ["gemini-2.5-pro", "gemini-2.0-flash"]
    assert llm.suggest_models(url["ollama"], ["llama3.1:8b", "nomic-embed-text:latest", "qwen3:8b"]) == ["llama3.1:8b", "qwen3:8b"]
    assert llm.suggest_models(base + "/v1", ["a", "b-embed", "c", "d", "e"]) == ["a", "c", "d"]
    assert all(p.get("keyUrl", "").startswith("https://") for p in llm.PRESETS)

    step("file tools stay in the project")
    files = llm.Files(proj, [], app.TEXT_EXTS, lambda: app.walk_project()[1])
    for bad in ("../secret.tex", str(tmp / "secret.tex"), ".env", "/etc/passwd"):
        refuses(lambda: files.run("Read", {"file_path": bad}))
        refuses(lambda: files.run("Write", {"file_path": bad, "content": "x"}))
    refuses(lambda: files.run("Write", {"file_path": "latexmkrc", "content": "system('x')"}), "text files")
    if os.name == "posix":
        (proj / "link.tex").symlink_to(tmp / "secret.tex")
        refuses(lambda: files.run("Read", {"file_path": "link.tex"}), "outside")
        refuses(lambda: files.run("Write", {"file_path": "link.tex", "content": "x"}), "outside")
        (proj / "link.tex").unlink()
    refuses(lambda: files.run("Edit", {"file_path": "main.tex", "old_string": "e", "new_string": "x"}), "times")
    assert "3\tHello wrold." in files.run("Read", {"file_path": "main.tex", "offset": 3, "limit": 1})[0]
    assert files.run("Glob", {"pattern": "**/*.tex"})[0] == "main.tex"
    assert files.run("Grep", {"pattern": "wro"})[0] == "main.tex:3: Hello wrold."

    step("a chat message: read, look at a picture, edit, compile")
    Service.script = [
        (400, {"error": {"message": "Unknown parameter: stream_options"}}),
        call("Read", file_path="main.tex"), call("Read", file_path="pic.png"),
        call("Read", file_path="../secret.tex"),
        (200, [{"choices": [{"delta": {"tool_calls": [{"index": 0, "id": "bad", "function": {"name": "Edit", "arguments": "{oops"}}]}}]}]),
        call("Edit", file_path="main.tex", old_string="wrold", new_string="world"), say("Fixed ", "the typo.")]
    app.S.job = {"state": "running", "changes": {}}
    app.chat_worker({"message": "Fix the typo", "model": small, "effort": "low"})
    kinds = [(i["kind"], i["msg"]) for i in app.S.transcript]
    print(*kinds, sep="\n")
    assert app.S.job["state"] == "done" and "Hello world." in (proj / "main.tex").read_text(encoding="utf-8")
    assert ("claude", "Fixed the typo.") in kinds and app.S.job["changes"].get("main.tex") and app.S.undo
    assert (proj / "main.pdf").exists()
    assert "stream_options" in Service.seen[0] and not {"stream_options", "reasoning_effort"} & Service.seen[1].keys()
    last = Service.seen[-1]["messages"]
    assert "SECRET" not in json.dumps(last) and "outside the project" in json.dumps(last)
    assert any(isinstance(m["content"], list) and m["content"][-1]["type"] == "image_url" for m in last)
    for m in last:
        for c in m.get("tool_calls") or []:
            json.loads(c["function"]["arguments"])
            assert c["id"] == "bad" or c["extra_content"] == {"sig": "s"}, c
    assert KEY not in app.LOG_PATH.read_text(encoding="utf-8")

    step("the conversation goes on; a model that can't see images still works; services that don't stream")
    n = len(last)
    Service.script = [(400, {"error": {"message": "This model does not support image input"}}),
                      (200, {"choices": [{"message": {"role": "assistant", "content": "Yes."}}]})]
    app.chat_worker({"message": "Sure?", "model": small})
    sent = Service.seen[-1]["messages"]
    assert len(sent) == n + 2 and "image_url" not in json.dumps(sent), len(sent)
    assert app.S.transcript[-1]["msg"] == "Yes."

    step("errors and Stop leave a conversation that can go on")
    Service.script = [(429, {"error": {"message": "quota"}})]
    app.chat_worker({"message": "x", "model": small})
    assert app.S.job["state"] == "error" and "limit or credit" in app.S.transcript[-1]["msg"]
    Service.script = ["hang"]
    t = threading.Thread(target=app.chat_worker, args=({"message": "slow", "model": small},))
    t.start()
    time.sleep(0.7)
    app.S.cancelled, began = True, time.time()
    t.join(5)
    assert not t.is_alive() and time.time() - began < 2, "Stop took too long"
    app.S.cancelled = False
    Service.script = [say("Back.")]
    app.chat_worker({"message": "again", "model": small})
    assert len(Service.seen[-1]["messages"]) == n + 4 and app.S.transcript[-2]["msg"] == "Back."

    step("a removed service says so")
    llm.remove_service(app.LLM_FILE, svc["id"])
    app.chat_worker({"message": "x", "model": small})
    assert "isn't set up any more" in app.S.transcript[-1]["msg"]

    step("choosing the compiler")
    assert app.engine() == "pdf" and app.compiler_view()["chosen"] == "auto"
    refuses(lambda: app.choose_compiler("sh"))
    (proj / "main.tex").write_text("% !TEX program = xelatex\n" + DOC, encoding="utf-8")
    assert app.engine() == "xe"
    for name in app.COMPILERS:
        app.choose_compiler(name)
        assert app.engine() == name and app.COMPILERS[name] in app.system_prompt()
        res = app.compile_tex(force=True)
        if app.compiler_installed(name):
            assert res["ok"], (name, res)
            assert app.synctex_view("main.tex", 4), f"no SyncTeX with {name}"
            (proj / "main.tex").write_text(DOC.replace("Hello", "\\input{../secret.tex}"), encoding="utf-8")
            res = app.compile_tex()
            assert not res["ok"] and not (proj / "main.pdf").exists(), f"{name} put a file from outside in the PDF"
            (proj / "main.tex").write_text("% !TEX program = xelatex\n" + DOC, encoding="utf-8")
            print(app.COMPILERS[name], "compiles, and keeps files from outside the project out of the PDF")
        else:
            assert not res["ok"] and "isn't installed" in res["errors"], res
            print(app.COMPILERS[name], "isn't installed here")
    app.choose_compiler("auto")
    assert app.engine() == "xe"

    step("Tectonic: files from outside the project never reach a PDF")
    rules = "main.pdf ../out.txt : main.tex \\\n  in put.tex \\\n  ../sec ret.tex\n"
    (proj / "t.fls").write_text(texsafety.fls_from_rules(rules, proj), encoding="utf-8")
    found = texsafety.outside(proj.resolve(), proj.resolve() / "t.fls")
    assert [(k, Path(f).name) for k, f in found] == [("write", "out.txt"), ("read", "sec ret.tex")], found
    if shutil.which("tectonic"):
        (proj / "main.tex").write_text(DOC.replace("Hello", "\\input{../secret.tex}"), encoding="utf-8")
        app.choose_compiler("tectonic")
        res = app.compile_tex()
        assert not res["ok"] and res["blocked"]["kind"] == "files" and not (proj / "main.pdf").exists(), res
        (proj / "main.tex").write_text(DOC.replace("Hello", "\\oops"), encoding="utf-8")
        res = app.compile_tex()
        assert not res["ok"] and "main.tex:3: Undefined control sequence" in res["errors"], res
        print("checked")

    step("only Tectonic on the computer: the page asks once, for this project or all of them")
    (proj / "main.tex").write_text(DOC, encoding="utf-8")
    app.choose_compiler("auto")
    real_installed = app.compiler_installed
    app.compiler_installed = lambda name: name == "tectonic"
    try:
        res = app.compile_tex(force=True)
        assert not res["ok"] and res["blocked"] == {"kind": "tectonic", "wanted": "pdfLaTeX"}, res
        assert app.compiler_view()["auto"] == "pdf"
        app.choose_compiler("tectonic")                     # Just this project
        assert app.engine() == "tectonic" and app.compiler_block() is None
        app.choose_compiler("auto")
        assert app.compiler_block()["blocked"]["kind"] == "tectonic"
        app.trust_tectonic_everywhere()                     # all my projects
        assert app.engine() == "tectonic" and app.compiler_view()["auto"] == "tectonic" and app.compiler_block() is None
        if shutil.which("tectonic"):
            res = app.compile_tex(force=True)
            assert res["ok"], res
            print("compiles with Tectonic once allowed")
        app.compiler_installed = lambda name: name in ("tectonic", "pdf")
        assert app.engine() == "pdf", "Tectonic stands in only when the document's own compiler is missing"
        app.compiler_installed = lambda name: False
        assert "installer" in app.compiler_block()["errors"] and "blocked" not in app.compiler_block()
    finally:
        app.compiler_installed = real_installed
        data = texsafety.load_trust(app.TRUST_FILE)
        data.pop("tectonic", None)
        app.save_trust(data)

    step("Claude Code can be installed from the page")
    real_cmd, real_installer = app.claude_command, dict(app.CLAUDE_INSTALLER)
    try:
        app.claude_command = lambda: None
        for k in app.CLAUDE_INSTALLER:
            app.CLAUDE_INSTALLER[k] = [sys.executable, "-c", "print('installing'); import sys; sys.exit(1)"]
        assert app.start_claude_install() is None and app.install_view()["state"] == "running"
        for _ in range(100):
            if app.install_view()["state"] != "running":
                break
            time.sleep(0.1)
        assert app.install_view() == {"state": "failed", "output": "installing\n"}, app.install_view()
        for k in app.CLAUDE_INSTALLER:
            app.CLAUDE_INSTALLER[k] = [sys.executable, "-c", "print('done')"]
        assert app.start_claude_install() is None
        app.claude_command = lambda: ["claude"]             # what the installer put in place
        for _ in range(100):
            if app.install_view()["state"] != "running":
                break
            time.sleep(0.1)
        assert app.install_view()["state"] == "done", app.install_view()
    finally:
        app.claude_command = real_cmd
        app.CLAUDE_INSTALLER.update(real_installer)
        app.CLAUDE.update(checked=0.0, data=None)

    server.shutdown()
    shutil.rmtree(tmp, ignore_errors=True)
    print("\nAll LLM and compiler tests passed.")


if __name__ == "__main__":
    try:
        main()
    except BaseException:
        import traceback
        from smoke_test import annotate
        annotate(f"LLM and compiler test failed on {sys.platform}", traceback.format_exc())
        raise
