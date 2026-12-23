import json
import threading
import unittest
import urllib.error
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from typing import Any

import llm_keys

ORIGIN = "https://llm.example"


class FakeLiteLLM(BaseHTTPRequestHandler):
    keys: dict[str, dict[str, Any]]

    def log_message(self, format: str, *args: Any) -> None:
        pass

    def _json(self, value: Any) -> None:
        data = json.dumps(value).encode()
        self.send_response(200)
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self) -> None:
        # Returns every key: the service must not rely on LiteLLM's filter.
        self._json({"keys": list(self.keys.values())})

    def do_POST(self) -> None:
        body = json.loads(self.rfile.read(int(self.headers["Content-Length"])))
        if self.path == "/key/generate":
            token = f"hash{len(self.keys)}"
            self.keys[token] = body | {"token": token, "key_name": "sk-...x"}
            self._json({"key": f"sk-{token}"})
        elif self.path == "/key/block":
            self.keys[body["key"]]["blocked"] = True
            self._json({})
        else:
            for token in body["keys"]:
                del self.keys[token]
            self._json({})


class LlmKeysTest(unittest.TestCase):
    def serve(self, handler: type[BaseHTTPRequestHandler]) -> str:
        server = ThreadingHTTPServer(("127.0.0.1", 0), handler)
        threading.Thread(target=server.serve_forever, daemon=True).start()
        self.addCleanup(server.server_close)
        self.addCleanup(server.shutdown)
        return f"http://127.0.0.1:{server.server_port}"

    def setUp(self) -> None:
        FakeLiteLLM.keys = {}
        self.config = config = llm_keys.Config(
            litellm_url=self.serve(FakeLiteLLM),
            public_url=ORIGIN,
            master_key="sk-master",
            proxy_secret="secret",
            models=["qwen"],
            max_keys=3,
            rpm_limit=60,
            max_parallel_requests=4,
        )
        handler = llm_keys.make_handler(config)
        handler.log_message = lambda *_: None  # type: ignore[method-assign]
        self.url = self.serve(handler)

    def request(
        self,
        path: str = "/",
        form: dict[str, str] | None = None,
        user: str = "alice",
        **headers: str,
    ) -> tuple[int, str]:
        defaults = {"Remote-User": user, "X-Proxy-Secret": "secret", "Origin": ORIGIN}
        request = urllib.request.Request(
            self.url + path,
            data=None if form is None else urllib.parse.urlencode(form).encode(),
            headers=defaults | {k.replace("_", "-"): v for k, v in headers.items()},
        )
        try:
            with urllib.request.urlopen(request) as response:
                return response.status, response.read().decode()
        except urllib.error.HTTPError as e:
            with e:
                return e.code, e.read().decode()

    def test_create_and_revoke(self) -> None:
        status, page = self.request("/create", {"name": "laptop"})
        self.assertEqual(status, 200)
        self.assertIn("sk-hash0", page)
        self.assertNotIn("sk-hash0", self.request()[1])
        self.assertEqual(self.request("/revoke", {"token": "hash0"})[0], 200)
        self.assertEqual(FakeLiteLLM.keys, {})

    def test_other_users_keys_are_off_limits(self) -> None:
        self.request("/create", {"name": "laptop"})
        self.assertNotIn("laptop</td>", self.request(user="bob")[1])
        self.assertEqual(
            self.request("/revoke", {"token": "hash0"}, user="bob")[0], 400
        )
        self.assertIn("hash0", FakeLiteLLM.keys)

    def test_blocks_only_departed_people(self) -> None:
        self.request("/create", {"name": "laptop"})
        self.request("/create", {"name": "laptop"}, user="bob")
        FakeLiteLLM.keys["svc"] = {"token": "svc", "user_id": "k9", "key_alias": "k9"}
        members = llm_keys.parse_members("dn: uid=alice\nuid: Alice\n")
        store = llm_keys.KeyStore(self.config)
        self.assertEqual(store.block_departed(members), ["bob/laptop"])
        self.assertEqual(store.block_departed(members), [])

    def test_empty_ldap_result_blocks_nobody(self) -> None:
        with self.assertRaises(SystemExit):
            llm_keys.parse_members("")

    def test_needs_proxy_secret(self) -> None:
        self.assertEqual(self.request(X_Proxy_Secret="wrong")[0], 403)
        self.assertEqual(self.request(X_Proxy_Secret="")[0], 403)

    def test_needs_user(self) -> None:
        self.assertEqual(self.request(user="")[0], 403)

    def test_refuses_cross_site_post(self) -> None:
        self.assertEqual(
            self.request("/create", {"name": "x"}, Origin="https://evil")[0], 403
        )
        self.assertEqual(FakeLiteLLM.keys, {})

    def test_key_limit_holds_for_parallel_requests(self) -> None:
        with ThreadPoolExecutor(8) as pool:
            results = pool.map(
                lambda i: self.request("/create", {"name": f"k{i}"})[0], range(8)
            )
            self.assertEqual(sorted(results), [200] * 3 + [400] * 5)
        self.assertEqual(len(FakeLiteLLM.keys), 3)

    def test_rejects_markup_in_names(self) -> None:
        status, page = self.request("/create", {"name": "<script>"})
        self.assertEqual(status, 400)
        self.assertNotIn("<script>", page)


if __name__ == "__main__":
    unittest.main()
