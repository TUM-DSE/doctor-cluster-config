{
  # Serve Qwen4-35B-A3B via vLLM's OpenAI-compatible API.
  # Runs as a Docker container because nixpkgs has no maintained CUDA-enabled
  # vLLM package. Qwen's FP8 checkpoint is an MoE with ~3B active parameters;
  # its weights take ~40GiB of the 48GB A40, while the 20GB n-gram table stays
  # in host RAM. That leaves only ~2.5GiB of VRAM for the KV cache (about 170k
  # tokens), so it lives in host RAM as well.
  # A third-party 4-bit pack would be faster and leave 20GB for KV, but did
  # worse than FP8 on a hard coding task.
  # Flags follow https://vllm.ai/blog/2026-12-04-qwen4-35b-a3b, minus the
  # NVFP4 KV cache, which needs SM89 or newer.
  virtualisation.oci-containers = {
    backend = "docker";
    containers.vllm = {
      # Qwen4 on a quantised checkpoint needs vLLM > 0.35.0; no release has it
      # yet, so pin the nightly that was tested on jack (0.36.0rc1.dev97).
      image = "vllm/vllm-openai@sha256:4ecad8240f9038c6c582579945250829939701086b1196f28b752e771b4d3d42";
      environment.VLLM_USE_RUST_FRONTEND = "1";
      cmd = [
        "--model"
        "Qwen/Qwen4-35B-A3B-FP8"
        "--served-model-name"
        "qwen4-35b-a3b"
        # Stable alias, so clients survive the next model switch.
        "qwen"
        # The checkpoint ships its own tokenizer and processor code.
        "--trust-remote-code"
        # Cap multimodal items per prompt so vLLM's encoder profiling run
        # reserves less VRAM; video is disabled entirely.
        "--limit-mm-per-prompt"
        ''{"image":4,"video":0}''
        "--host"
        "::"
        "--port"
        "8000"
        "--max-model-len"
        "auto"
        # The default of 256 needs more recurrent-state cache blocks and
        # per-request hot buffers than fit into the VRAM left over.
        "--max-num-seqs"
        "8"
        "--kv-cache-dtype"
        "fp8"
        # KV cache in host RAM: 64GiB fit the full 1M context.
        "--attention-config"
        ''{"hisparse_config":{"auto_total_host_mem_gib":64}}''
        "--gpu-memory-utilization"
        "0.96"
        "--reasoning-parser"
        "qwen4"
        # Required for OpenAI-style tool/function calling (e.g. coding agents)
        "--enable-auto-tool-choice"
        "--tool-call-parser"
        "qwen4"
        # Always report token usage (incl. prefix-cache hits) to clients.
        "--enable-force-include-usage"
        "--enable-prompt-tokens-details"
        "--disable-uvicorn-access-log"
        "--speculative-config"
        ''{"method":"mtp","num_speculative_tokens":3}''
      ];
      volumes = [ "/var/lib/vllm/huggingface:/root/.cache/huggingface" ];
      extraOptions = [
        "--device=nvidia.com/gpu=all"
        "--ipc=host"
        # Host networking so the API is reachable over IPv6 (retiolum) as well;
        # docker port publishing without userland-proxy is IPv4-only.
        "--network=host"
      ];
    };
  };

  networking.firewall.allowedTCPPorts = [ 8000 ];

  # vLLM exposes KV-cache usage, throughput and latency histograms on /metrics;
  # telegraf re-exports them on :9273 where prometheus already scrapes.
  services.telegraf.extraConfig.inputs.prometheus = [
    {
      urls = [ "http://localhost:8000/metrics" ];
      metric_version = 2;
      tags.app = "vllm";
    }
  ];

  systemd.tmpfiles.rules = [ "d /var/lib/vllm/huggingface 0755 root root -" ];
}
