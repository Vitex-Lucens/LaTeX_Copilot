"""
Any LLM, not just Claude Code: chat services that speak the OpenAI "chat completions" protocol.

That covers OpenAI, Gemini, Mistral, DeepSeek, OpenRouter, Anthropic's API and most others, plus models running
on this computer (Ollama, LM Studio, llama.cpp, vLLM). Claude Code brings its own file tools; here the app runs
them itself: Read, Edit, Write, Glob and Grep, which only reach the project folder. The model can't run commands.

The services (address, key, models) are kept in ~/.cache/latex-copilot/llm.json, which only this user can read.
Keys are sent to their own service and nowhere else: never to the page, never to the log, never on a redirect.

Only the Python standard library is used.
"""

import base64
import fnmatch
import ipaddress
import json
import os
import queue
import re
import secrets
import threading
import urllib.error
import urllib.request
from pathlib import Path
from urllib.parse import urlparse

PRESETS = [   # offered when adding a service: where its key comes from, and which of its models to offer first
    {"id": "openai", "name": "OpenAI", "url": "https://api.openai.com/v1", "keyUrl": "https://platform.openai.com/api-keys",
     "about": "ChatGPT's models. The key comes from OpenAI's developer site, which bills by use, separately from a "
              "ChatGPT subscription.",
     "prefer": [r"^gpt-\d+(\.\d+)?$", r"^gpt-\d+(\.\d+)?-mini$", r"^gpt-4o$"]},
    {"id": "gemini", "name": "Google Gemini", "url": "https://generativelanguage.googleapis.com/v1beta/openai",
     "keyUrl": "https://aistudio.google.com/apikey", "about": "Google's models. The key comes from Google AI Studio.",
     "prefer": [r"^gemini-\d+(\.\d+)?-pro$", r"^gemini-\d+(\.\d+)?-flash$"]},
    {"id": "anthropic", "name": "Anthropic API", "url": "https://api.anthropic.com/v1",
     "keyUrl": "https://platform.claude.com/settings/keys",
     "about": "Claude, billed by use. With a Claude subscription (Pro, Max, Team or Enterprise), use Sign in to "
              "Claude instead.",
     "prefer": [r"^claude-sonnet-", r"^claude-opus-", r"^claude-haiku-"]},
    {"id": "mistral", "name": "Mistral", "url": "https://api.mistral.ai/v1", "keyUrl": "https://console.mistral.ai/api-keys",
     "about": "Mistral's models.", "prefer": [r"^mistral-large-latest$", r"^mistral-medium-latest$", r"^mistral-small-latest$"]},
    {"id": "deepseek", "name": "DeepSeek", "url": "https://api.deepseek.com/v1", "keyUrl": "https://platform.deepseek.com/api_keys",
     "about": "DeepSeek's models.", "prefer": [r"^deepseek-chat$", r"^deepseek-reasoner$"]},
    {"id": "openrouter", "name": "OpenRouter", "url": "https://openrouter.ai/api/v1", "keyUrl": "https://openrouter.ai/keys",
     "about": "One key for models from many companies.",
     "prefer": [r"^anthropic/claude-sonnet-", r"^openai/gpt-\d+(\.\d+)?$", r"^google/gemini-\d+(\.\d+)?-pro$"]},
    {"id": "ollama", "name": "Ollama (this computer)", "url": "http://localhost:11434/v1", "local": True,
     "keyUrl": "https://ollama.com/download",
     "about": "Free, and nothing leaves your computer. Install Ollama, download a model in it that supports tools, "
              "and keep Ollama open."},
    {"id": "lmstudio", "name": "LM Studio (this computer)", "url": "http://localhost:1234/v1", "local": True,
     "keyUrl": "https://lmstudio.ai",
     "about": "Free, and nothing leaves your computer. Download a model in LM Studio, then start its local server "
              "(in its Developer tab)."},
]
# Model names that aren't for chatting (pictures, speech, embeddings and so on), left out of the suggestions
NOT_CHAT = re.compile(r"embed|tts|whisper|dall-e|image|audio|realtime|moderation|transcri|search|davinci|babbage|"
                      r"rerank|guard|ocr|aqa|veo|imagen|lyria|speech|sora|computer-use|codex", re.I)
DATED = re.compile(r"-?\d{4}-?\d{2}-?\d{2}$|-?\d{4}$|-?(preview|exp|experimental)\b.*$", re.I)
MAX_STEPS = 150            # requests in one turn, so a confused model can't go on for ever
READ_LINES = 2000
MAX_RESULT = 60_000        # characters of one tool result
MAX_IMAGE = 8 * 1024 * 1024
IDLE_TIMEOUT = 600         # seconds without a word from the service (a local model can take a while to load)
IMAGES = {".png": "image/png", ".jpg": "image/jpeg", ".jpeg": "image/jpeg", ".gif": "image/gif", ".webp": "image/webp"}


class LlmError(Exception):
    def __init__(self, message: str, status: int = 0):
        super().__init__(message)
        self.status = status


class Cancelled(Exception):
    pass


# --------------------------------------------------------------------------- #
# The services
# --------------------------------------------------------------------------- #

def load(path: Path) -> list[dict]:
    try:
        data = json.loads(path.read_text(encoding="utf-8"))
        return [s for s in data["services"] if s.get("id") and s.get("url")]
    except (OSError, ValueError, KeyError, TypeError, AttributeError):
        return []


def store(path: Path, services: list[dict]):
    path.parent.mkdir(parents=True, exist_ok=True)
    tmp = path.with_suffix(".tmp")
    tmp.unlink(missing_ok=True)
    fd = os.open(tmp, os.O_WRONLY | os.O_CREAT | os.O_EXCL, 0o600)     # private from the start: it holds keys
    with os.fdopen(fd, "w", encoding="utf-8") as f:
        json.dump({"services": services}, f, indent=1)
    os.replace(tmp, path)


def public(service: dict) -> dict:
    """A service as the page sees it: without its key."""
    return {"id": service["id"], "name": service["name"], "url": service["url"], "models": service["models"],
            "hasKey": bool(service.get("key"))}


def private_host(host: str) -> bool:
    if host == "localhost" or host.endswith(".localhost"):
        return True
    try:
        ip = ipaddress.ip_address(host)
        return ip.is_loopback or ip.is_private
    except ValueError:
        return False


def clean_url(url: str) -> str:
    url = (url or "").strip().rstrip("/")
    for tail in ("/chat/completions", "/models"):
        if url.endswith(tail):
            url = url[:-len(tail)]
    u = urlparse(url)
    if u.scheme not in ("http", "https") or not u.hostname:
        raise ValueError("The address should look like https://api.example.com/v1")
    if u.username or u.password or u.query or u.fragment:
        raise ValueError("The address can't contain a name, password or query. Put the key in its own field.")
    if u.scheme == "http" and not private_host(u.hostname):
        raise ValueError("Use https:// for services on the internet, so your key and documents are encrypted.")
    return url


def save_service(path: Path, body: dict) -> dict:
    """Add a service, or change one (body["id"]). An empty key keeps the saved one, unless the address moved."""
    services = load(path)
    old = next((s for s in services if s["id"] == body.get("id")), None)
    url = clean_url(body.get("url", ""))
    models = [m.strip() for m in (body.get("models") or []) if isinstance(m, str) and m.strip()]
    if not models:
        raise ValueError("Give at least one model name.")
    key = (body.get("key") or "").strip()
    if re.search(r"[^\x21-\x7e]", key):
        raise ValueError("That key contains spaces or unusual characters. Copy it again.")
    if not key and old:
        if urlparse(old["url"])[:2] == urlparse(url)[:2]:
            key = old.get("key", "")
        elif old.get("key"):
            raise ValueError("The address changed, so enter the key for the new one.")
    service = {"id": old["id"] if old else secrets.token_hex(4), "name": (body.get("name") or "").strip()[:60]
               or urlparse(url).hostname, "url": url, "key": key, "models": list(dict.fromkeys(models))}
    store(path, [service if s is old else s for s in services] if old else services + [service])
    return service


def remove_service(path: Path, sid: str):
    store(path, [s for s in load(path) if s["id"] != sid])


def find(path: Path, choice: str | None) -> tuple[dict, str] | None:
    """`svc:<service id>:<model>` (what the model menu sends) -> (service, model)."""
    if not choice or not choice.startswith("svc:"):
        return None
    _, sid, model = (choice.split(":", 2) + [""])[:3]
    for s in load(path):
        if s["id"] == sid and model in s["models"]:
            return s, model
    return None


# --------------------------------------------------------------------------- #
# Requests
# --------------------------------------------------------------------------- #

class NoRedirect(urllib.request.HTTPRedirectHandler):
    def redirect_request(self, *args, **kwargs):      # a redirect would take the key along to another address
        return None


OPENER = urllib.request.build_opener(NoRedirect)
LOCAL_OPENER = urllib.request.build_opener(NoRedirect, urllib.request.ProxyHandler({}))


def open_url(service: dict, path: str, body: dict | None = None, timeout: float = 30):
    headers = {"Content-Type": "application/json", "Accept": "application/json, text/event-stream",
               "User-Agent": "latex-copilot"}
    if service.get("key"):
        headers["Authorization"] = "Bearer " + service["key"]
    req = urllib.request.Request(service["url"] + path, data=None if body is None else json.dumps(body).encode(),
                                 headers=headers, method="GET" if body is None else "POST")
    local = private_host(urlparse(service["url"]).hostname or "")
    try:
        return (LOCAL_OPENER if local else OPENER).open(req, timeout=timeout)
    except urllib.error.HTTPError as e:
        raise LlmError(explain(service, e.code, e.read(20_000).decode("utf-8", "replace")), e.code) from None
    except (urllib.error.URLError, OSError) as e:
        why = getattr(e, "reason", e)
        raise LlmError(f"Couldn't reach {service['name']} at {service['url']}: {why}."
                       + (" Is it running?" if local else "")) from None


def explain(service: dict, status: int, text: str) -> str:
    try:
        data = json.loads(text)
        data = data[0] if isinstance(data, list) and data else data
        err = data.get("error", data)
        detail = err.get("message") if isinstance(err, dict) else err
        detail = str(detail or data.get("message") or data.get("detail") or text)
    except (ValueError, AttributeError):
        detail = text
    detail = re.sub(r"\s+", " ", detail).strip()[:600]
    if service.get("key"):
        detail = detail.replace(service["key"], "…")
    hint = {401: "It didn't accept the key.", 403: "It refused the request.", 404: "Check the address and the model name.",
            429: "The limit or credit for this key has been reached."}.get(status, "")
    if 300 <= status < 400:
        return f"{service['name']} redirects to another address. Enter that address instead."
    return f"{service['name']} answered with an error ({status}). {hint} {detail}".replace("  ", " ").strip()


def list_models(service: dict) -> list[str]:
    """The models a service offers, which also checks the address and the key."""
    with open_url(service, "/models") as r:
        try:
            data = json.loads(r.read(5_000_000))
        except ValueError:
            raise LlmError(f"{service['name']} didn't answer like an OpenAI-compatible service. Check the address "
                           "(it usually ends in /v1).") from None
    items = data.get("data") or data.get("models") or [] if isinstance(data, dict) else data
    names = [str(m.get("id") or m.get("name") or "") if isinstance(m, dict) else str(m) for m in items]
    return sorted({n.removeprefix("models/") for n in names if n})


def _version(name: str) -> tuple:
    return tuple(int(x) for x in re.findall(r"\d+", DATED.sub("", name))[:4])


def suggest_models(url: str, names: list[str], limit: int = 3) -> list[str]:
    """The models to offer first, so nobody has to know their names: the kinds the service's preset prefers, newest
    first; models on this computer are all the user's own choice; otherwise the first few that are for chatting."""
    chat = [n for n in names if not NOT_CHAT.search(n)] or list(names)
    preset = next((p for p in PRESETS if p["url"] == url), None)
    if preset and preset.get("local"):
        return chat[:8]
    picked: list[str] = []
    for pattern in (preset or {}).get("prefer", []):
        hits = [n for n in chat if re.search(pattern, n) and n not in picked]
        if hits:
            # the newest version; of equals, a plain name (which follows updates) over a dated or preview one
            picked.append(max(hits, key=lambda n: (_version(n), not DATED.search(n), -len(n))))
    return (picked or chat)[:limit]


def stream(service: dict, body: dict, cancelled):
    """Send a request and yield the answer's JSON chunks. Read on another thread, so Stop works at once."""
    q: queue.Queue = queue.Queue()
    gone = threading.Event()

    def read():
        try:
            with open_url(service, "/chat/completions", body, timeout=IDLE_TIMEOUT) as r:
                if "text/event-stream" not in (r.headers.get("Content-Type") or ""):
                    q.put(json.loads(r.read()))             # a service that doesn't stream
                    return
                for raw in r:
                    if gone.is_set():
                        return
                    line = raw.decode("utf-8", "replace").strip()
                    if line.startswith("data:"):
                        data = line[5:].strip()
                        if data == "[DONE]":
                            return
                        if data:
                            q.put(json.loads(data))
        except LlmError as e:
            q.put(e)
        except (OSError, ValueError) as e:
            q.put(LlmError(f"The connection to {service['name']} broke off: {e}"))
        except Exception as e:  # noqa: BLE001  (http.client's own errors, for example)
            q.put(LlmError(f"{service['name']}: {type(e).__name__}: {e}"))
        finally:
            q.put(None)

    threading.Thread(target=read, daemon=True, name="llm-request").start()
    try:
        while True:
            if cancelled():
                raise Cancelled
            try:
                item = q.get(timeout=0.2)
            except queue.Empty:
                continue
            if item is None:
                return
            if isinstance(item, Exception):
                raise item
            if isinstance(item, dict) and item.get("error"):
                raise LlmError(explain(service, 0, json.dumps(item)).replace(" (0)", ""))
            yield item
    finally:
        gone.set()


def ask(service: dict, body: dict, cancelled, on_text) -> tuple[dict, dict]:
    """One request -> (the assistant's message, token usage)."""
    text, calls, places, extra, usage, finish = [], [], [], {}, {}, None
    for chunk in stream(service, body, cancelled):
        usage = chunk.get("usage") or usage
        for choice in (chunk.get("choices") or [])[:1]:
            d = choice.get("delta") or choice.get("message") or {}
            finish = choice.get("finish_reason") or finish
            if isinstance(d.get("content"), str) and d["content"]:
                text.append(d["content"])
                on_text(d["content"])
            if d.get("reasoning_content"):                  # DeepSeek wants it back while tools are in use
                extra["reasoning_content"] = extra.get("reasoning_content", "") + d["reasoning_content"]
            for c in d.get("tool_calls") or []:
                merge_call(calls, places, c)
    for c in calls:
        c["id"] = c.get("id") or "call_" + secrets.token_hex(8)
    msg = {"role": "assistant", "content": "".join(text) or None}
    if calls:
        msg.update(tool_calls=calls, **extra)
    if not calls and not msg["content"]:
        raise LlmError(f"{service['name']} sent an empty answer"
                       + (f" ({finish})" if finish and finish != "stop" else "") + ". Try again, or another model.")
    if finish == "length" and not calls:
        msg["content"] += "\n\n*(The answer was cut off at the model's length limit.)*"
    return msg, usage


def merge_call(calls: list[dict], places: list, part: dict):
    """Put a streamed piece of a tool call where it belongs. places: each call's index in the stream."""
    fn, i, at = part.get("function") or {}, part.get("index"), None
    if i is not None:
        at = next((n for n in reversed(range(len(calls))) if places[n] == i), None)
        if at is not None and fn.get("name") and part.get("id") and calls[at].get("id") not in (None, part["id"]):
            at = None                                       # some services number every call 0
    elif calls and not (part.get("id") or fn.get("name")):
        at = len(calls) - 1
    if at is None:
        calls.append({"type": "function", "function": {"name": "", "arguments": ""}})
        places.append(i)
        at = len(calls) - 1
    cur = calls[at]
    if part.get("id"):
        cur["id"] = part["id"]
    if fn.get("name"):
        cur["function"]["name"] = fn["name"]
    args = fn.get("arguments")
    if args:
        cur["function"]["arguments"] += args if isinstance(args, str) else json.dumps(args)
    for k, v in part.items():                               # e.g. Gemini's thought signatures, which it wants back
        if k not in ("id", "index", "type", "function"):
            cur[k] = v


# --------------------------------------------------------------------------- #
# The file tools
# --------------------------------------------------------------------------- #

def tool(name: str, description: str, required: list[str], **props) -> dict:
    return {"type": "function", "function": {"name": name, "description": description, "parameters": {
        "type": "object", "properties": props, "required": required}}}


STR, INT = {"type": "string"}, {"type": "integer"}
TOOLS = [
    tool("Read", "Read a file. Text comes back with line numbers (a number and a tab before each line, which are not "
         "part of the file). Images (png, jpg) are shown to you. Use offset and limit to read part of a long file.",
         ["file_path"], file_path={**STR, "description": "Path relative to the project folder"},
         offset={**INT, "description": "First line to read (1 = the first)"},
         limit={**INT, "description": "How many lines"}),
    tool("Edit", "Replace text in a file. old_string must match the file exactly, including spaces and line breaks, "
         "and occur only once, unless replace_all is true. Leave out the line numbers that Read shows.",
         ["file_path", "old_string", "new_string"], file_path=STR, old_string=STR, new_string=STR,
         replace_all={"type": "boolean"}),
    tool("Write", "Create a text file, or replace a whole file. Prefer Edit for changes to an existing file.",
         ["file_path", "content"], file_path=STR, content=STR),
    tool("Glob", "List the project's files whose path matches a pattern, such as **/*.tex", ["pattern"], pattern=STR),
    tool("Grep", "Search the project's text files with a regular expression. Gives path:line: text.", ["pattern"],
         pattern=STR, glob={**STR, "description": "Only files matching this, e.g. *.tex"}),
]


class Files:
    """Runs the tools. `root` can be read and changed, `extra` folders only read. Hidden files are off limits."""

    def __init__(self, root: Path, extra: list[str], text_exts: set[str], listing):
        self.root = root.resolve()
        self.extra = [Path(d).resolve() for d in extra]
        self.text_exts = text_exts
        self.listing = listing                              # () -> every file in the project

    def path(self, given: str, write: bool = False) -> Path:
        if not isinstance(given, str) or not given.strip():
            raise ValueError("file_path is missing")
        p = (self.root / given).resolve()                   # follows links, so one can't lead out of the project
        for base in [self.root] + ([] if write else self.extra):
            if p != base and p.is_relative_to(base):
                if any(part.startswith(".") for part in p.relative_to(base).parts):
                    raise ValueError(f"{given} is a hidden file, which is off limits")
                return p
        raise ValueError(f"{given} is outside the project folder")

    def name(self, p: Path) -> str:
        return p.relative_to(self.root).as_posix() if p.is_relative_to(self.root) else str(p)

    def run(self, name: str, a: dict) -> tuple[str, dict | None]:
        """-> (text for the model, image to show it)"""
        if name == "Read":
            return self.read(a)
        if name == "Edit":
            return self.edit(a), None
        if name == "Write":
            p = self.writable(a.get("file_path"))
            if not isinstance(a.get("content"), str):
                raise ValueError("content is missing")
            p.parent.mkdir(parents=True, exist_ok=True)
            p.write_text(a["content"], encoding="utf-8")
            return f"Wrote {self.name(p)}", None
        if name == "Glob":
            pat = str(a.get("pattern") or "*")
            hits = [f for f in map(self.name, self.listing()) if matches(f, pat)]
            return "\n".join(hits[:500]) or "No files match.", None
        if name == "Grep":
            return self.grep(a), None
        raise ValueError(f"There is no tool called {name}. Use Read, Edit, Write, Glob or Grep.")

    def writable(self, given) -> Path:
        p = self.path(given, write=True)
        if p.suffix.lower() not in self.text_exts:
            raise ValueError(f"Only text files can be written ({', '.join(sorted(self.text_exts))})")
        return p

    def read(self, a: dict) -> tuple[str, dict | None]:
        p = self.path(a.get("file_path"))
        if not p.is_file():
            raise ValueError(f"{a['file_path']} doesn't exist")
        mime = IMAGES.get(p.suffix.lower())
        if mime:
            if p.stat().st_size > MAX_IMAGE:
                raise ValueError("That image is too large to show")
            url = f"data:{mime};base64," + base64.b64encode(p.read_bytes()).decode()
            return f"{self.name(p)} is shown in the next message.", {"type": "image_url", "image_url": {"url": url}}
        data = p.read_bytes()
        if b"\0" in data[:4096]:
            raise ValueError("That isn't a text file or an image")
        lines = data.decode("utf-8", "replace").splitlines()
        first = max(1, int(a.get("offset") or 1))
        last = min(len(lines), first - 1 + max(1, int(a.get("limit") or READ_LINES)))
        out, size = [], 0
        for n in range(first, last + 1):
            row = f"{n}\t{lines[n - 1]}"
            size += len(row) + 1
            if size > MAX_RESULT and out:
                last = n - 1
                break
            out.append(row[:MAX_RESULT])
        if last < len(lines):
            out.append(f"(Lines {first}-{last} of {len(lines)}. Use offset to read on.)")
        return "\n".join(out) or "(No lines there.)", None

    def edit(self, a: dict) -> str:
        p = self.writable(a.get("file_path"))
        old, new = a.get("old_string"), a.get("new_string")
        if not isinstance(old, str) or not isinstance(new, str) or not old:
            raise ValueError("old_string and new_string are both needed")
        if not p.is_file():
            raise ValueError(f"{a['file_path']} doesn't exist. Use Write to create it.")
        text = p.read_text(encoding="utf-8")                # (line endings come out as \n)
        n = text.count(old)
        if not n:
            raise ValueError("old_string isn't in the file. Read that part again and copy it exactly.")
        if n > 1 and a.get("replace_all") is not True:
            raise ValueError(f"old_string occurs {n} times. Include more of the text around it, or set replace_all.")
        p.write_text(text.replace(old, new), encoding="utf-8")
        return f"Edited {self.name(p)}" + (f" ({n} places)" if n > 1 else "")

    def grep(self, a: dict) -> str:
        try:
            rx = re.compile(str(a.get("pattern") or ""))
        except re.error:
            rx = re.compile(re.escape(str(a["pattern"])))
        hits = []
        for p in self.listing():
            rel = self.name(p)
            if p.suffix.lower() not in self.text_exts or (a.get("glob") and not matches(rel, str(a["glob"]))):
                continue
            for n, line in enumerate(p.read_text(encoding="utf-8", errors="replace").splitlines(), 1):
                if rx.search(line[:5000]):
                    hits.append(f"{rel}:{n}: {line.strip()[:300]}")
                    if len(hits) >= 200:
                        return "\n".join(hits) + "\n(More lines match; narrow the search.)"
        return "\n".join(hits) or "No lines match."


def matches(path: str, pattern: str) -> bool:
    pattern = pattern.removeprefix("./")
    return (fnmatch.fnmatch(path, pattern) or fnmatch.fnmatch(path, pattern.replace("**/", ""))
            or ("/" not in pattern and fnmatch.fnmatch(path.rsplit("/", 1)[-1], pattern)))


# --------------------------------------------------------------------------- #
# A turn: ask, run the tools it wants, ask again, until it answers without using any
# --------------------------------------------------------------------------- #

class Chat:
    """A conversation with a service, kept in memory while the app runs."""

    def __init__(self, service_id: str, system: str):
        self.id = f"{service_id}-{secrets.token_hex(6)}"
        self.messages: list[dict] = [{"role": "system", "content": system}]
        self.no_images = False
        self.plain: set[str] = set()                        # models that refused the optional settings


def run_turn(chat: Chat, service: dict, model: str, effort: str | None, prompt: str, images: list[Path], files: Files,
             cancelled, on_text, on_message, on_tool, on_usage) -> str:
    """One turn of the conversation. Returns the last answer; raises LlmError or Cancelled."""
    content: list[dict] | str = prompt
    shown = []
    for p in images:
        try:
            shown.append(files.read({"file_path": str(p)})[1])
        except (ValueError, OSError):
            pass
    if any(shown) and not chat.no_images:
        content = [{"type": "text", "text": prompt}, *filter(None, shown)]
    start = len(chat.messages)
    chat.messages.append({"role": "user", "content": content})
    try:
        for _ in range(MAX_STEPS):
            msg, usage = request(chat, service, model, effort, cancelled, on_text)
            chat.messages.append(msg)
            on_usage(usage)
            if msg["content"]:
                on_message(msg["content"])
            if not msg.get("tool_calls"):
                return msg["content"]
            pictures = []
            for call in msg["tool_calls"]:
                if cancelled():
                    raise Cancelled
                name = call["function"]["name"]
                try:
                    try:
                        args = json.loads(call["function"]["arguments"] or "{}")
                    except ValueError:
                        args = None
                    if not isinstance(args, dict):
                        call["function"]["arguments"] = "{}"      # sent back as it was, it would be refused
                        raise ValueError("The arguments weren't valid JSON")
                    on_tool(name, str(args.get("file_path") or args.get("pattern") or ""))
                    result, picture = files.run(name, args)
                except (ValueError, TypeError, OSError) as e:     # the model can correct itself
                    result, picture = f"Error: {e}", None
                if picture and chat.no_images:
                    result, picture = "Error: this model can't look at images. Work from the text.", None
                if picture:
                    pictures.append(picture)
                chat.messages.append({"role": "tool", "tool_call_id": call["id"], "content": result})
            if pictures:      # most services don't take images in a tool's result, so they follow as a message
                chat.messages.append({"role": "user", "content": [
                    {"type": "text", "text": "The image" + "s" * (len(pictures) > 1) + " you asked to see:"}, *pictures]})
        raise LlmError(f"{model} didn't finish within {MAX_STEPS} steps, so it was stopped.")
    except (LlmError, Cancelled):
        mend(chat.messages, start)
        raise


def mend(messages: list[dict], start: int):
    """After a turn that broke off, every tool call still needs a result, or the service refuses the conversation."""
    if len(messages) == start + 1:
        messages.pop()                                      # nothing came of it: as if it was never sent
        return
    answered = {m.get("tool_call_id") for m in messages}
    for m in messages[start:]:
        for c in m.get("tool_calls") or []:
            if c["id"] not in answered:
                messages.append({"role": "tool", "tool_call_id": c["id"], "content": "Stopped."})


def request(chat: Chat, service: dict, model: str, effort: str | None, cancelled, on_text) -> tuple[dict, dict]:
    """Ask, leaving out what this service or model turns out not to support."""
    while True:
        body = {"model": model, "messages": chat.messages, "tools": TOOLS, "stream": True}
        if model not in chat.plain:
            body["stream_options"] = {"include_usage": True}
            if effort:
                body["reasoning_effort"] = effort
        try:
            return ask(service, body, cancelled, on_text)
        except LlmError as e:
            if e.status not in (400, 404, 415, 422, 500):
                raise
            if re.search(r"image|vision|multimodal|content.{0,40}(string|text)", str(e), re.I) and drop_images(chat):
                continue
            if "stream_options" in body and e.status in (400, 422):
                chat.plain.add(model)
                continue
            if re.search(r"tool|function", str(e), re.I):
                raise LlmError(f"{e} Latex-Copilot needs a model that supports tools (function calling).", e.status) from None
            raise


def drop_images(chat: Chat) -> bool:
    """The model can't see images: leave them out from now on. False if there weren't any."""
    found = False
    for m in chat.messages:
        if isinstance(m.get("content"), list):
            text = "\n".join(c["text"] for c in m["content"] if c["type"] == "text")
            m["content"] = text + "\n(The images were left out: this model can't look at images.)"
            found = True
    chat.no_images = chat.no_images or found
    return found
