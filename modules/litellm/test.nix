# From the self-service page to a fake vLLM.
{ pkgs, lib, ... }:
let
  backends = {
    steve = "127.0.0.2";
    jamie = "127.0.0.3";
    jack = "127.0.0.4";
    polly = "127.0.0.5";
  };
  fakeVllm = pkgs.writers.writePython3 "fake-vllm" { doCheck = false; } ''
    import json
    import sys
    from http.server import BaseHTTPRequestHandler, HTTPServer


    class Handler(BaseHTTPRequestHandler):
        def do_POST(self):
            self.rfile.read(int(self.headers["Content-Length"]))
            ok = self.headers["Authorization"] == "Bearer sk-vllm"
            message = {"role": "assistant", "content": "pong"}
            choice = {"index": 0, "finish_reason": "stop", "message": message}
            body = json.dumps({
                "id": "1", "object": "chat.completion", "created": 1, "model": "qwen",
                "choices": [choice],
                "usage": {"prompt_tokens": 1, "completion_tokens": 1, "total_tokens": 2},
            }).encode()
            self.send_response(200 if ok else 401)
            self.send_header("Content-Type", "application/json")
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)


    HTTPServer((sys.argv[1], 8000), Handler).serve_forever()
  '';
in
{
  name = "litellm";

  nodes.machine = { pkgs, ... }: {
    imports = [
      ./default.nix
      ./k9-key.nix
      ../llm-keys
    ];
    virtualisation.memorySize = 4096;
    virtualisation.cores = 4;

    networking.hosts = lib.mapAttrs' (
      host: ip: lib.nameValuePair ip [ "${host}.dos.cit.tum.de" ]
    ) backends;
    systemd.services = lib.mapAttrs' (
      host: ip:
      lib.nameValuePair "fake-vllm-${host}" {
        wantedBy = [ "multi-user.target" ];
        serviceConfig.ExecStart = "${fakeVllm} ${ip}";
      }
    ) backends;

    services.litellm.environmentFile = "/etc/litellm.env";
    dse.llmKeys.environmentFile = "/etc/litellm.env";
    dse.llmKeys.listMembers = pkgs.writeShellScript "members" "cat /etc/members";
    environment.etc.members = {
      text = "uid: alice\n";
      mode = "0644";
    };
    environment.etc."litellm.env".text = ''
      LITELLM_MASTER_KEY=sk-master
      LITELLM_SALT_KEY=sk-salt
      LITELLM_K9_KEY=sk-k9-0123456789
      VLLM_API_KEY=sk-vllm
      LLM_KEYS_PROXY_SECRET=proxy-secret
    '';
  };

  testScript = ''
    import re


    def chat(key):
        return machine.succeed(
            "curl -s -o /dev/null -w '%{http_code}' http://127.0.0.1:4000/v1/chat/completions"
            f" -H 'Authorization: Bearer {key}' -H 'Content-Type: application/json'"
            """ -d '{"model": "qwen", "messages": [{"role": "user", "content": "ping"}]}'"""
        ).strip()


    def backend():
        headers = machine.succeed(
            "curl -s --fail-with-body -o /dev/null -D - http://127.0.0.1:4000/v1/chat/completions"
            " -H 'Authorization: Bearer sk-k9-0123456789' -H 'Content-Type: application/json'"
            """ -d '{"model": "qwen", "messages": [{"role": "user", "content": "ping"}]}'"""
        )
        match = re.search(r"x-litellm-model-api-base: http://(\w+)\.", headers)
        assert match, headers
        return match.group(1)


    def page(args, user="alice"):
        return machine.succeed(
            f"curl -s --fail-with-body http://127.0.0.1:4001{args} -H 'Remote-User: {user}'"
            " -H 'X-Proxy-Secret: proxy-secret' -H 'Origin: https://llm.dos.cit.tum.de'"
        )


    machine.wait_for_unit("litellm-k9-key.service", timeout=600)
    machine.wait_for_open_port(4001)

    with subtest("LiteLLM needs a key"):
        assert chat("sk-wrong") in ("400", "401"), chat("sk-wrong")

    with subtest("K-9's key works"):
        assert chat("sk-k9-0123456789") == "200", chat("sk-k9-0123456789")

    with subtest("jack only serves while the faster GPUs are down"):
        machine.succeed("systemctl stop fake-vllm-jamie.service fake-vllm-polly.service")
        used = {backend() for _ in range(10)}
        assert used == {"steve"}, used
        machine.succeed("systemctl stop fake-vllm-steve.service")
        used = {backend() for _ in range(10)}
        assert used == {"jack"}, used
        machine.succeed("systemctl start fake-vllm-steve.service")
        with machine.nested("waiting for steve to take over again"):
            retry(lambda _: backend() == "steve", timeout_seconds=150)

    with subtest("a self-made key works until it is revoked"):
        created = page("/create -d name=laptop")
        match = re.search(r"<pre>(sk-[^<]+)</pre>", created)
        assert match, created
        key = match.group(1)
        assert chat(key) == "200", chat(key)

        token = re.search(r'name="token" value="([^"]+)"', page("/"))
        assert token, page("/")
        assert "laptop</td>" not in page("/", user="bob")
        page(f"/revoke -d token={token.group(1)}")
        assert chat(key) == "401", chat(key)

    with subtest("people who left lose their key"):
        keys = {}
        for user in ("alice", "bob"):
            match = re.search(r"<pre>(sk-[^<]+)</pre>", page("/create -d name=pc", user=user))
            assert match
            keys[user] = match.group(1)
            assert chat(keys[user]) == "200", user
        machine.succeed("systemctl start llm-keys-block-departed.service")
        assert chat(keys["alice"]) == "200", chat(keys["alice"])
        assert chat(keys["bob"]) in ("401", "403"), chat(keys["bob"])
        assert chat("sk-k9-0123456789") == "200", chat("sk-k9-0123456789")

        machine.succeed("echo > /etc/members")
        machine.fail("systemctl start llm-keys-block-departed.service")
        assert chat(keys["alice"]) == "200", chat(keys["alice"])

    with subtest("keys survive a restart"):
        machine.succeed("systemctl restart litellm.service")
        machine.wait_for_unit("litellm-k9-key.service", timeout=600)
        assert chat("sk-k9-0123456789") == "200", chat("sk-k9-0123456789")
  '';
}
