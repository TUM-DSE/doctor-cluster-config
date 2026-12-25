"""Self-service page for LiteLLM virtual keys.

nginx on doctor does the login and passes the user name in Remote-User.
"""

import hmac
import html
import json
import os
import re
import socket
import sys
import threading
import urllib.error
import urllib.parse
import urllib.request
from dataclasses import dataclass
from http import HTTPStatus
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
from typing import Any

NAME_RE = re.compile(r"[A-Za-z0-9][A-Za-z0-9 ._-]{0,39}")
MAX_BODY = 4096
DOCS_URL = "https://github.com/TUM-DSE/doctor-cluster-config/blob/master/docs/llm.md"

STYLE = """
:root { color-scheme: light dark; font-family: system-ui, sans-serif; }
body { max-width: 50rem; margin: 2rem auto; padding: 0 1rem; line-height: 1.5; }
table { width: 100%; border-collapse: collapse; }
th, td { text-align: left; padding: .4rem; border-bottom: 1px solid #8886; }
pre, .new { background: #8882; padding: .8rem; border-radius: .4rem; overflow-x: auto; }
form { margin: 0; }
"""


@dataclass(frozen=True)
class Config:
    litellm_url: str
    public_url: str
    master_key: str
    proxy_secret: str
    models: list[str]
    max_keys: int
    rpm_limit: int
    max_parallel_requests: int


class UserError(Exception):
    pass


class KeyStore:
    def __init__(self, config: Config) -> None:
        self.config = config
        self.create_lock = threading.Lock()

    def _call(self, path: str, body: dict[str, Any] | None = None) -> Any:
        request = urllib.request.Request(
            self.config.litellm_url + path,
            data=None if body is None else json.dumps(body).encode(),
            headers={
                "Authorization": f"Bearer {self.config.master_key}",
                "Content-Type": "application/json",
            },
        )
        with urllib.request.urlopen(request, timeout=30) as response:
            return json.load(response)

    def user_keys(self, user: str) -> list[dict[str, Any]]:
        query = urllib.parse.urlencode(
            {"user_id": user, "return_full_object": "true", "size": 100}
        )
        keys = self._call(f"/key/list?{query}")["keys"]
        return [key for key in keys if key.get("user_id") == user]

    def create(self, user: str, name: str) -> str:
        if not NAME_RE.fullmatch(name):
            raise UserError(
                "Names are up to 40 letters, digits, spaces, dots, dashes or underscores."
            )
        # LiteLLM wants aliases to be unique across all users.
        alias = f"{user}/{name}"
        with self.create_lock:
            keys = self.user_keys(user)
            if len(keys) >= self.config.max_keys:
                raise UserError(
                    f"You already have {self.config.max_keys} keys. Revoke one first."
                )
            if any(key.get("key_alias") == alias for key in keys):
                raise UserError("You already have a key with this name.")
            return self._call(
                "/key/generate",
                {
                    "user_id": user,
                    "key_alias": alias,
                    "models": self.config.models,
                    "rpm_limit": self.config.rpm_limit,
                    "max_parallel_requests": self.config.max_parallel_requests,
                },
            )["key"]

    def block_departed(self, members: set[str]) -> list[str]:
        keys: list[dict[str, Any]] = []
        page = 1
        while True:
            query = urllib.parse.urlencode(
                {"return_full_object": "true", "size": 100, "page": page}
            )
            result = self._call(f"/key/list?{query}")
            keys += result["keys"]
            if page >= result.get("total_pages", 1):
                break
            page += 1

        blocked = []
        for key in keys:
            user, alias = key.get("user_id") or "", key.get("key_alias") or ""
            # Keys of services are not named after a person.
            if not user or not alias.startswith(f"{user}/") or key.get("blocked"):
                continue
            if user.lower() not in members:
                self._call("/key/block", {"key": key["token"]})
                blocked.append(alias)
        return blocked

    def revoke(self, user: str, token: str) -> None:
        if not any(key.get("token") == token for key in self.user_keys(user)):
            raise UserError("This key does not exist.")
        self._call("/key/delete", {"keys": [token]})


def pi_config(config: Config) -> str:
    model = {
        "id": config.models[0],
        "name": "Qwen 4 (DSE)",
        "contextWindow": 1048576,
        "reasoning": True,
        "input": ["text", "image"],
        "compat": {
            "supportsDeveloperRole": False,
            "thinkingFormat": "qwen-chat-template",
            "reasoningEffortMap": {"minimal": "low", "medium": "high"},
        },
    }
    provider = {
        "baseUrl": f"{config.public_url}/v1",
        "api": "openai-completions",
        "apiKey": "sk-...",
        "models": [model],
    }
    return json.dumps({"providers": {"dse": provider}}, indent=2)


def render(
    config: Config,
    user: str,
    keys: list[dict[str, Any]],
    *,
    new_key: str | None = None,
    error: str | None = None,
) -> str:
    esc = html.escape
    rows = "".join(
        f"""<tr><td>{esc((key.get("key_alias") or "").removeprefix(user + "/"))}</td>
<td><code>{esc(key.get("key_name") or "")}</code></td>
<td>{"blocked" if key.get("blocked") else "active"}</td>
<td><form method="post" action="/revoke">
<input type="hidden" name="token" value="{esc(key["token"])}">
<button>Revoke</button></form></td></tr>"""
        for key in keys
    )
    notice = f'<p role="alert"><strong>{esc(error)}</strong></p>' if error else ""
    if new_key:
        notice += f"""<div class="new"><p>Your new key. Copy it now, it is not shown again:</p>
<pre>{esc(new_key)}</pre></div>"""
    model = esc(config.models[0])
    return f"""<!doctype html>
<html lang="en"><head><meta charset="utf-8"><title>LLM API keys</title>
<meta name="viewport" content="width=device-width"><style>{STYLE}</style></head>
<body><h1>LLM API keys</h1><p>Logged in as <strong>{esc(user)}</strong>.</p>{notice}
<table><thead><tr><th>Name</th><th>Key</th><th>Status</th><th></th></tr></thead>
<tbody>{rows or '<tr><td colspan="4">No keys yet.</td></tr>'}</tbody></table>
<h2>New key</h2>
<form method="post" action="/create"><label>Name <input name="name" required maxlength="40"
placeholder="laptop"></label> <button>Create</button></form>
<p>Up to {config.max_keys} keys. They work for as long as you have a chair account.</p>
<h2>Usage</h2>
<p>More in the <a href="{DOCS_URL}">documentation</a>.</p>
<h3>curl</h3>
<pre>export OPENAI_BASE_URL={esc(config.public_url)}/v1
export OPENAI_API_KEY=sk-...
curl $OPENAI_BASE_URL/chat/completions -H "Authorization: Bearer $OPENAI_API_KEY" \\
  -H "Content-Type: application/json" \\
  -d '{{"model": "{model}", "messages": [{{"role": "user", "content": "Hi"}}]}}'</pre>
<h3>pi</h3>
<p>Put this into <code>~/.pi/agent/models.json</code>, then run
<code>pi --provider dse --model {model}</code>:</p>
<pre>{esc(pi_config(config))}</pre>
</body></html>"""


def make_handler(config: Config) -> type[BaseHTTPRequestHandler]:
    store = KeyStore(config)

    class Handler(BaseHTTPRequestHandler):
        def _reply(self, status: HTTPStatus, body: str) -> None:
            data = body.encode()
            self.send_response(status)
            self.send_header("Content-Type", "text/html; charset=utf-8")
            self.send_header("Content-Length", str(len(data)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("X-Frame-Options", "DENY")
            self.send_header(
                "Content-Security-Policy",
                "default-src 'none'; style-src 'unsafe-inline'; form-action 'self'; "
                "frame-ancestors 'none'; base-uri 'none'",
            )
            self.end_headers()
            self.wfile.write(data)

        def _user(self) -> str | None:
            # The port is reachable without going through nginx, so the user
            # name only counts together with the secret nginx adds.
            secret = self.headers.get("X-Proxy-Secret", "")
            if not hmac.compare_digest(secret.encode(), config.proxy_secret.encode()):
                return None
            return self.headers.get("Remote-User") or None

        def _page(self, user: str, **kwargs: str | None) -> None:
            status = HTTPStatus.BAD_REQUEST if kwargs.get("error") else HTTPStatus.OK
            self._reply(status, render(config, user, store.user_keys(user), **kwargs))

        def _handle(self, *, post: bool) -> None:
            user = self._user()
            if user is None:
                self._reply(HTTPStatus.FORBIDDEN, "Forbidden")
                return
            try:
                if post:
                    self._post(user)
                elif self.path == "/":
                    self._page(user)
                else:
                    self._reply(HTTPStatus.NOT_FOUND, "Not found")
            except UserError as e:
                self._page(user, error=str(e))
            except (urllib.error.URLError, TimeoutError) as e:
                self.log_error("LiteLLM request failed: %s", e)
                self._reply(HTTPStatus.BAD_GATEWAY, "LiteLLM is not available.")

        def _post(self, user: str) -> None:
            if self.headers.get("Origin") != config.public_url:
                self._reply(HTTPStatus.FORBIDDEN, "Cross-site request refused.")
                return
            length = self.headers.get("Content-Length", "")
            if not length.isdecimal() or int(length) > MAX_BODY:
                self._reply(HTTPStatus.BAD_REQUEST, "Bad request")
                return
            form = urllib.parse.parse_qs(
                self.rfile.read(int(length)).decode(errors="replace")
            )
            if self.path == "/create":
                name = form.get("name", [""])[0].strip()
                self._page(user, new_key=store.create(user, name))
            elif self.path == "/revoke":
                store.revoke(user, form.get("token", [""])[0])
                self._page(user)
            else:
                self._reply(HTTPStatus.NOT_FOUND, "Not found")

        def do_GET(self) -> None:
            self._handle(post=False)

        def do_POST(self) -> None:
            self._handle(post=True)

    return Handler


def parse_members(ldif: str) -> set[str]:
    members = {
        line.removeprefix("uid: ").strip().lower()
        for line in ldif.splitlines()
        if line.startswith("uid: ")
    }
    if not members:
        # Rather a broken query than an empty chair.
        raise SystemExit("LDAP returned no users, not blocking anyone")
    return members


class Server(ThreadingHTTPServer):
    address_family = socket.AF_INET6


def main() -> None:
    settings = json.loads(Path(os.environ["LLM_KEYS_CONFIG"]).read_text())
    host, port = settings.pop("host"), settings.pop("port")
    config = Config(
        **settings,
        master_key=os.environ["LITELLM_MASTER_KEY"],
        proxy_secret=os.environ["LLM_KEYS_PROXY_SECRET"],
    )
    if not config.proxy_secret:
        raise SystemExit("LLM_KEYS_PROXY_SECRET is empty")
    if sys.argv[1:] == ["block-departed"]:
        for alias in KeyStore(config).block_departed(parse_members(sys.stdin.read())):
            print(f"blocked {alias}")
        return
    Server((host, port), make_handler(config)).serve_forever()


if __name__ == "__main__":
    main()
