# LLMs on our GPUs

Members of the chair can use the LLMs on our GPUs, also from outside the TUM
network. For questions about our servers there is also [K-9](./k9.md) in Slack.

|          |                                                      |
| -------- | ---------------------------------------------------- |
| API keys | <https://llm.dos.cit.tum.de>, RBG/CIT password or passkey |
| Base URL | `https://llm.dos.cit.tum.de/v1` (OpenAI-compatible)  |
| Model    | `qwen`: currently Qwen4-35B-A3B, 1M tokens of context, reads images, calls tools |
| Limits   | per key: 60 requests per minute, 8 in parallel       |

Only `/v1/chat/completions` and `/v1/models` are available. The GPUs are shared
with experiments, so the service can be slow or down for a while.

A key works for as long as you have a chair account. Use one per device or
program, so that you can revoke them separately.

## curl

```console
$ curl https://llm.dos.cit.tum.de/v1/chat/completions \
    -H "Authorization: Bearer sk-..." \
    -H "Content-Type: application/json" \
    -d '{"model": "qwen", "messages": [{"role": "user", "content": "Hi"}]}'
```

## pi

`~/.pi/agent/models.json`:

```json
{
  "providers": {
    "dse": {
      "baseUrl": "https://llm.dos.cit.tum.de/v1",
      "api": "openai-completions",
      "apiKey": "sk-...",
      "models": [
        {
          "id": "qwen",
          "name": "Qwen 4 (DSE)",
          "contextWindow": 1048576,
          "reasoning": true,
          "input": [
            "text",
            "image"
          ],
          "compat": {
            "supportsDeveloperRole": false,
            "thinkingFormat": "qwen-chat-template",
            "reasoningEffortMap": {
              "minimal": "low",
              "medium": "high"
            }
          }
        }
      ]
    }
  }
}
```

Then run `pi --provider dse --model qwen`. To keep the key out of the file, let pi
run a command: `"apiKey": "!rbw get dse-llm-api-key"`.

## How it works

doctor does TLS and the login, and forwards to LiteLLM on jack
([modules/litellm](../modules/litellm), [modules/llm-keys](../modules/llm-keys)).
LiteLLM spreads the requests over the hosts that run vLLM
([modules/vllm.nix](../modules/vllm.nix)). A daily job blocks the keys of people
who are no longer in the chair's LDAP.

If you need the GPU of one of these hosts, run `systemctl stop docker-vllm` there
and `systemctl start docker-vllm` when you are done. LiteLLM uses the other hosts
in the meantime.
