---
layout:     post
title:      "cudamemcpy-tuner: cudaMemcpying up to 5x faster on a B300"
date:       2026-11-15 03:00:00 -0400
summary:    cudamemcpy
categories: cudamemcpy
thumbnail:  "/assets/images/posts/2025-03-13/thumbnails/thumbnail-1.svg"
comments:   true
tags:
 - cudamemcpy
mermaid:
    enabled: true
    zoomable: true
---

I built `cudamemcpy-tuner`, a tool that can improve pageable copies between the CPU and GPU up to 5x faster without requiring any modifications to the original application<span class="sidenote-ref"></span><span class="sidenote">No AI was used in writing. AI was used for visualizations and graphs</span>.

Here are some instances where one can see a speedup:
```python
# Copying tensors 
a = np.zeros((1024, 3, 224, 224), dtype=np.float32)
b = torch.from_numpy(a).to("cuda") 
c = jax.device_put(a)

# Huggingface model loading
model = AutoModel.from_pretrained("Qwen/Qwen3-8B", device_map="cuda")
```

```c
size_t size = 1024 * 1024 * 1024; // 1 GB
void* a = malloc(size);
cudaMalloc(&b, size);
cudaMemcpy(b, a, size, cudaMemcpyHostToDevice); // or cudaMemcpy(b, a, size, cudaMemcpyHostToDevice);
```

Here are the results on a B300 node:

{% include image.html path="/assets/images/posts/2026-10-31/microbenchmarks/b300-htod-1g.svg" width="90%" text="Pageable HtoD Copy Bandwidth (Higher is better)" %}

{% include image.html path="/assets/images/posts/2026-10-31/datacenter/b300-selected.svg" width="110%" text="Speedups on various workloads with cudamemcpy-tuner" %}

Here's a link to ask [ChatGPT](https://chatgpt.com/?hints=search&prompt=Read%20https%3A%2F%2Fmaknee.github.io%2Fblog%2F2026%2FCudaMemcpy%2F%20and%20give%20me%20a%20concise%20TL%3BDR%20in%205%20bullet%20points.%20Explain%20what%20it%20is%2C%20how%20it%20works%2C%20and%20any%20important%20limitations.) or [Claude](https://claude.ai/new?q=Read%20https%3A%2F%2Fmaknee.github.io%2Fblog%2F2026%2FCudaMemcpy%2F%20and%20give%20me%20a%20concise%20TL%3BDR%20in%205%20bullet%20points.%20Explain%20what%20it%20is%2C%20how%20it%20works%2C%20and%20any%20important%20limitations.) for a TL;DR of this article.

<details markdown="1" style="font-size: 1.2em; margin: 1em 0;">
<summary style="cursor: pointer; font-weight: bold;">Main takeaways</summary>

- Pageable copy optimization comes from copying with more buffers and threads
- [cudamemcpy.com](cudamemcpy.com) keeps track of the benchmark. Share your tuned file for others to use by sending a [PR](https://github.com/Maknee/cudamemcpy-tuner)

Graphs with full breakdown for b300 and 3090:

{% include image.html path="/assets/images/posts/2026-10-31/other/b300-all.svg" width="100%" text="Workloads for B300 (Higher is better)" %}
{% include image.html path="/assets/images/posts/2026-10-31/other/rtx3090-all.svg" width="100%" text="Workloads for 3090 (Higher is better)" %}

</details>

{% include post_rail.html %}

# Using cudamemcpy-tuner

To improve pageable memory transfers you can just run: 

```bash
cmt tune -- llama-cli -hf unsloth/Qwen3.8-27B-GGUF
```

And that's it<span class="sidenote-ref"></span><span class="sidenote">You can also improve performance by passing --search instant for immediate estimated setting or --search full for finding a better configuration suited for your setup</span>.

<p style="border: 1px solid #d97757; padding: 0.75rem 1rem;">
  <strong>
    I’m looking for opportunities in LLM serving and performance engineering in 2027:
    <a href="mailto:henry@maknee.com">Email</a>
  </strong>
</p>

# Pageable and pinned transfers

{% include image.html path="/assets/images/posts/2026-10-31/explanations/paged-vs-pinned-copy.svg" width="100%" text="Pageable copies go to an intermediate pinned buffer and then to the GPU while pinned copies go directly to the GPU" %}

The GPU DMA engine cannot read pageable memory as the OS is free to move the memory. So, pageable memory is first copied to a small pinned buffer and then the GPU DMA engine sends it over to the GPU. Pinned memory gets copied directly to the GPU.

It's recommended to use pinned memory for copying from the same buffer over and over again like dataloading or kv caching offloading. [Allocating pinned memory is resource intensive](https://docs.nvidia.com/cuda/cuda-c-best-practices-guide/index.html#pinned-memory) and [the OS cannot swap the memory out](https://docs.pytorch.org/tutorials/intermediate/pinmem_nonblock.html). Paged memory could be used for one off copies like model loading.

# What brought this idea to mind

Throughout the years, I kept on seeing the same images over and over again with tutorials on the difference between pinned and pageable memory and PCIe link bandwidth. Below shows a few examples of what I mean:

Here's [a tutorial by NVIDIA in 2012 describing the pinned and pageable copies](https://developer.nvidia.com/blog/how-optimize-data-transfers-cuda-cc/)<span class="sidenote-ref"></span><span class="sidenote">In case you're unfamilar with pageable/pinnned memory or need a fresher, this is a great blog by NVIDIA to get context</span>

```c
Device: GeForce GTX 680
Transfer size (MB): 16

Pageable transfers
  Host to Device bandwidth (GB/s): 5.368503
  Device to Host bandwidth (GB/s): 5.627219

Pinned transfers
  Host to Device bandwidth (GB/s): 6.186581
  Device to Host bandwidth (GB/s): 6.670246
```

Another by pytorch, [showing pinned memory copies](https://docs.pytorch.org/tutorials/intermediate/pinmem_nonblock.html) with `tensor.pin_memory().to(device, non_blocking=True)` in 2024.

{% include image.html path="https://docs.pytorch.org/tutorials/_images/sphx_glr_pinmem_nonblock_001.png" width="50%" text="Graph showing pinned tensors taking 0.85x less time to copy than a pageable tensor" url_source="https://docs.pytorch.org/tutorials/intermediate/pinmem_nonblock.html" url_text="PyTorch tutorial"%}

I also frequently see PCIe bandwidth tests, especially by academic work and more hardware focused blogs documenting new chips' performance with microbenchmarks<span class="sidenote-ref"></span><span class="sidenote">If you're unfamilar with these graphs, X axis is the amount of bytes being copied. Y is the time it takes to copy the bytes by dividing the bytes by the seconds. Y is typically in GB/s. Higher GB/s is better.</span>.

{% include image.html path="/assets/images/posts/2026-10-31/motivation-graph-hf.png" width="80%" text="CPU to GPU copy bandwidth"  url_source="https://huggingfacetb-smol-training-playbook.hf.space/#cpu-to-gpu-communication" url_text="Huggingface smol training playbook"%}

<details markdown="1" style="font-size: 1.2em; margin: 1em 0;">
<summary style="cursor: pointer; font-weight: bold;">More graphs I've seen over the years</summary>

{% include image.html path="https://global.discourse-cdn.com/nvidia/original/3X/6/9/69f24d849894ec21de00afa457ad54d467bc0bda.jpeg" width="50%" text="Graph showing a sweep for transfer for pinned vs pageable" url_source="https://forums.developer.nvidia.com/t/why-is-the-transfer-throughput-low-when-transferring-small-size-data-from-host-to-device-or-device-to-host/153962" url_text="Nvidia forums"%}

{% include image.html path="https://substack-post-media.s3.amazonaws.com/public/images/e203aedf-301d-4081-aa6e-9dd35a0c77e6_1010x455.png" width="100%" text="Graph showing a sweep of CPU to GPU/CPU to GPU across sockets on MI300X" url_source="https://chipsandcheese.com/p/testing-amds-giant-mi300x" url_text="Chips and Cheese - MI300X"%}

{% include image.html path="/assets/images/posts/2026-10-31/motivation-graph-pvldb.png" width="100%" text="CPU to GPU copy bandwidth"  url_source="https://www.vldb.org/pvldb/vol18/p4350-kabic.pdf#page=9" url_text="Powerful GPUs or Fast Interconnects: Analyzing Relational Workloads on Modern GPUs"%}

{% include image.html path="/assets/images/posts/2026-10-31/motivation-graph-streambox.png" width="100%" text="CPU to GPU copy bandwidth"  url_source="https://www.usenix.org/system/files/atc24-wu-hao.pdf#page=9" url_text="Streambox paper"%}

</details>

One day something came to mind. Why are pageable copies that much slower than copies with pinned memory<span class="sidenote-ref"></span><span class="sidenote">Pinned PCIe copies hover around 85% of the max. For example, if motherboard/GPU are rated at ~32GB/s at PCIe 4.0, you can expect ~27GB/s copies. This is due to how PCIe protocol works for copies. There's a 20 byte overhead per payload least on [AMD](https://docs.amd.com/api/khub/documents/4uw~7uS2eK5x7lKbNdxWlw/content#page=8), which I assume should to be true for NVIDIA as well.</span>? Based on benchmarks I've seen with CPU copies, CPU copying are pretty fast compared to the PCIe transfer speeds<span class="sidenote-ref"></span><span class="sidenote">As per usual, these benchmarks don't represent what we will achieve, but a good idea of the potential maximum bandwith</span>.

Here's a graph on the copy bandwidth on recent-ish Intel CPUs:

{% include image.html path="/assets/images/posts/2026-10-31/motivation-graph-cpu-bandwidth.png" width="75%" text="Graph showing aggregate copy bandwidth of different Intel CPUs throughout the years (red modification shows year CPU was released)" url_source="https://www.hardwareluxx.de/index.php/artikel/hardware/prozessoren/64561-intels-comeback-granite-rapids-mit-96-kernen-im-test.html" url_text="Hardwareluxx"%}

In theory, they should overlap, if the CPU copying and GPU transfer are equal. `Transfer time = max(CPU copy, PCIE bandwidth)` and PCIE bandwidth *should* become the bottleneck if the CPU/Memory can sustain the copy bandwidth.

# How and why cudamemcpy-tuner optimizes copying

NVIDIA's cudamemcpy implementation copies data with two staging buffers by double buffering<span class="sidenote-ref"></span><span class="sidenote">For host to device copies, the buffer from pageable source buffer is copied to an intermediate pinned buffer. Then the GPU copies the data directly to the GPU memory</span>.

{% include image.html path="/assets/images/posts/2026-10-31/motivation-cuda-memcpy-default.svg" width="100%" text="An approximate version of NVIDIA's cudamemcpy implementation" %}

This tool runs cudamemcpy with multiple threads and staging buffers.

{% include image.html path="/assets/images/posts/2026-10-31/motivation-cuda-memcpy-multi.svg" width="100%" text="Tuned pageable copy. T CPU threads fill N staging buffers of a chosen byte size while the copy engine drains them" %}

The main takeaway is that the original implementation probably hasn't kept up in the last couple of years while PCIe bandwith and multithreaded copying had scaled since then.

<details markdown="1" style="font-size: 1.2em; margin: 1em 0;">
<summary style="cursor: pointer; font-weight: bold;">More context on why the original implementation may not be suitable for modern systems</summary>

I was taking a look at single core copying speeds for modern intel datacenter processors. Single core copying has kept to a relatively constant rate throughout the years.

{% include image.html path="/assets/images/posts/2026-10-31/motivation-core-bandwidth.png" width="80%" text="Streaming copy GB/s from 2010-2019" url_source="https://feacomp.com/wp-content/uploads/2023/03/7.-Simcenter-STAR-CCM-Hardware-for-HPC-.pdf#page=37" url_text="Siemen's benchmarks"%}

This is also what I saw from the B300 I ran on.

{% include image.html path="/assets/images/posts/2026-10-31/microbenchmarks/cpu/b300-cpu-vs-dma.svg" width="100%" text="Single threaded copies vs pageable cudamemcpy (higher is better)" %}

However, copying with more cores has scaled:

{% include image.html path="/assets/images/posts/2026-10-31/microbenchmarks/cpu/b300-cpu-threads-memcpy.svg" width="80%" text="Multithreaded copies vs pageable cudamemcpy (higher is better)" %}

</details>

# Workloads for meausuring Cudamemcpy performance

I wanted to build a benchmark that measures the tuner's impact on applications that people run day to day. In particular, I want representing workloads cover a range of hardware that is ran on: from a personal laptop to datacenters of GPUs<span class="sidenote-ref"></span><span class="sidenote">I'll refer to this as the `CMT benchmark`</span>.

I rented machines through [Vast.ai](https://vast.ai) and [Runpod](https://www.runpod.io)<span class="sidenote-ref"></span><span class="sidenote">Receipts are in [Money burned](#money-burned)</span>.

{% include fancy_table.html
    first_load="true"
    px="2"
    py="2"
    padx="2"
    pady="2"
    id="cmt-machines-table"
    show_calculations="false"
    headers="Machine,GPU,CPU,CPUs used,Driver"
    data="RTX 3090,RTX 3090 (PCIe 4.0 x16),Ryzen 7 7800X3D,8 cores,615.71.09
    RTX 5090 + Xeon,RTX 5090,2× Xeon Platinum 8481C,32 vCPUs,610.57.04
    B300,B300 SXM6,2× Xeon 6787P,16 vCPUs,595.91.07
    A100,A100 SXM4 40 GB,AMD EPYC 7003 (Milan&#44; VM),32 vCPUs,615.71.09
    RTX 5090 + Core Ultra,RTX 5090,Core Ultra 9 285K,24 cores,615.71.09"
%}

## Microbenchmarks

Let's see some microbenchmarks for two setups: one with a B300 and another with a 3090

{% include image.html path="/assets/images/posts/2026-10-31/microbenchmarks/b300-both-pinned-zoom.svg" width="100%" text="Copy bandwith (higher is better)" %}

{% include image.html path="/assets/images/posts/2026-10-31/microbenchmarks/rtx3090-both-pinned-zoom.svg" width="100%" text="Copy bandwith (higher is better)" %}

We can see that the optimized version vastly outperforms the default pageable copy (52GB/s vs ~10GB/s at 1GB), catching up to the pinned copies (~56GB/s). You may find the other graphs in the expanded sections or view the benchmarks on a website that I've hosted here: [cudamemcpy.com](cudamemcpy.com)<span class="sidenote-ref"></span><span class="sidenote">Feel free to share your tuned values by sending a [PR](https://github.com/Maknee/cudamemcpy-tuner)</span>.

<details markdown="1" style="font-size: 1.2em; margin: 1em 0;">
<summary style="cursor: pointer; font-weight: bold;">CPU microbenchmarks</summary>

Here are graphs for benchmarking a single core copying speed using various forms of copying on x86. Another graph shows how much the bandwidth improves with scaling.

B300:

{% include image.html path="/assets/images/posts/2026-10-31/microbenchmarks/cpu/b300-cpu-vs-dma.svg" width="80%" text="Single threaded copies vs pageable cudamemcpy (higher is better)" %}

{% include image.html path="/assets/images/posts/2026-10-31/microbenchmarks/cpu/b300-cpu-threads.svg" width="80%" text="Multithreaded copies vs pageable cudamemcpy (higher is better)" %}

3090:

{% include image.html path="/assets/images/posts/2026-10-31/microbenchmarks/cpu/rtx3090-cpu-vs-dma.svg" width="80%" text="Single threaded copies vs pageable cudamemcpy (higher is better)" %}

{% include image.html path="/assets/images/posts/2026-10-31/microbenchmarks/cpu/rtx3090-cpu-threads.svg" width="80%" text="Multithreaded copies vs pageable cudamemcpy (higher is better)" %}

Here we can get an idea of what the copying speeds are like. However, it may not represent the end to end speedup as the real workload performs a copy and then another copy using DMA to the GPU. 

</details>

<details markdown="1" style="font-size: 1.2em; margin: 1em 0;">
<summary style="cursor: pointer; font-weight: bold;">Bandwidth benchmarks for various machines (5090, a100, b300)</summary>

{% include image.html path="/assets/images/posts/2026-10-31/microbenchmarks/b300-both-pinned-zoom.svg" width="100%" text="Copy bandwith (higher is better)" %}
{% include image.html path="/assets/images/posts/2026-10-31/microbenchmarks/a100-both-pinned-zoom.svg" width="100%" text="Copy bandwith (higher is better)" %}
{% include image.html path="/assets/images/posts/2026-10-31/microbenchmarks/rtx5090-core-ultra-both-pinned-zoom.svg" width="100%" text="Copy bandwith (higher is better)" %}
{% include image.html path="/assets/images/posts/2026-10-31/microbenchmarks/rtx5090-xeon-both-pinned-zoom.svg" width="100%" text="Copy bandwith (higher is better)" %}
{% include image.html path="/assets/images/posts/2026-10-31/microbenchmarks/rtx5090-ryzen-both-pinned-zoom.svg" width="100%" text="Copy bandwith (higher is better)" %}

</details>

## Personal use

For home desktop setups, many applications are limited by the amount of VRAM. We can see speedups in workloads requiring offloading (from text, image generation) and some improvement in starting up inference engines (llama.cpp, vllm, sglang)

{% include image.html path="/assets/images/posts/2026-10-31/personal/rtx3090-personal.svg" width="100%" text="Workloads for Desktop (higher is better)" %}

Improvements:
- Low VRAM inference
  - text generation - llama.cpp moe offload (can't fit on machine). prefill improves
  - image generation - diffusers, Z-image, SDXL offloading with improved image/second
- Faster startup time
  - llama.cpp startup time (just barely with 1.01x!)
Didn't pan out
  - gaussian-splatting - I had hoped with offloaded improvements to offload splatting.
  - simulation - Oceananigans, was hoping it could benefit with offloading

<details markdown="1" style="font-size: 1.2em; margin: 1em 0;">
<summary style="cursor: pointer; font-weight: bold;">Workloads on other machines (5090, B300)</summary>

{% include image.html path="/assets/images/posts/2026-10-31/personal/rtx3090-personal.svg" width="100%" text="Desktop workloads (higher is better)" %}
{% include image.html path="/assets/images/posts/2026-10-31/personal/rtx5090-xeon-personal.svg" width="100%" text="Desktop workloads (higher is better)" %}
{% include image.html path="/assets/images/posts/2026-10-31/personal/rtx5090-ryzen-personal.svg" width="100%" text="Desktop workloads (higher is better)" %}
{% include image.html path="/assets/images/posts/2026-10-31/personal/b300-personal.svg" width="100%" text="Desktop workloads (higher is better)" %}

</details>


<details markdown="1" style="font-size: 1.2em; margin: 1em 0;">
<summary style="cursor: pointer; font-weight: bold;">KUTrace runs for workloads</summary>

**PyTorch tensor .to(cuda) / .cpu()**

{% include image.html path="/assets/images/posts/2026-10-31/kutrace/workloads/tensors_torch_stock.png" width="100%" text="No modifications, PyTorch tensor copies. <a href='/assets/images/posts/2026-10-31/kutrace/htmls/workloads/tensors_torch_stock.html' target='_blank'>(View interactive KUtrace)</a>" %}

{% include image.html path="/assets/images/posts/2026-10-31/kutrace/workloads/tensors_torch_hook.png" width="100%" text="cudamemcpy-tuner, PyTorch tensor copies. <a href='/assets/images/posts/2026-10-31/kutrace/htmls/workloads/tensors_torch_hook.html' target='_blank'>(View interactive KUtrace)</a>" %}

**PyTorch async checkpoint save (DCP)**

{% include image.html path="/assets/images/posts/2026-10-31/kutrace/workloads/checkpoint_async_torch_stock.png" width="100%" text="No modifications, first staging save. <a href='/assets/images/posts/2026-10-31/kutrace/htmls/workloads/checkpoint_async_torch_stock.html' target='_blank'>(View interactive KUtrace)</a>" %}

{% include image.html path="/assets/images/posts/2026-10-31/kutrace/workloads/checkpoint_async_torch_hook.png" width="100%" text="cudamemcpy-tuner, first staging save. <a href='/assets/images/posts/2026-10-31/kutrace/htmls/workloads/checkpoint_async_torch_hook.html' target='_blank'>(View interactive KUtrace)</a>" %}

**ResNet-152 training, activations on CPU**

{% include image.html path="/assets/images/posts/2026-10-31/kutrace/workloads/activation_offload_stock.png" width="100%" text="No modifications, training steps with activation offload. <a href='/assets/images/posts/2026-10-31/kutrace/htmls/workloads/activation_offload_stock.html' target='_blank'>(View interactive KUtrace)</a>" %}

{% include image.html path="/assets/images/posts/2026-10-31/kutrace/workloads/activation_offload_hook.png" width="100%" text="cudamemcpy-tuner, training steps with activation offload. <a href='/assets/images/posts/2026-10-31/kutrace/htmls/workloads/activation_offload_hook.html' target='_blank'>(View interactive KUtrace)</a>" %}

**FLUX.2 klein image generation**

{% include image.html path="/assets/images/posts/2026-10-31/kutrace/workloads/diffusers_flux2_klein_stock.png" width="100%" text="No modifications, one image. <a href='/assets/images/posts/2026-10-31/kutrace/htmls/workloads/diffusers_flux2_klein_stock.html' target='_blank'>(View interactive KUtrace)</a>" %}

{% include image.html path="/assets/images/posts/2026-10-31/kutrace/workloads/diffusers_flux2_klein_hook.png" width="100%" text="cudamemcpy-tuner, one image. <a href='/assets/images/posts/2026-10-31/kutrace/htmls/workloads/diffusers_flux2_klein_hook.html' target='_blank'>(View interactive KUtrace)</a>" %}

**llama.cpp MoE prefill (experts on CPU)**

{% include image.html path="/assets/images/posts/2026-10-31/kutrace/workloads/llama_stock.png" width="100%" text="No modifications, steady-state prefill. <a href='/assets/images/posts/2026-10-31/kutrace/htmls/workloads/llama_stock.html' target='_blank'>(View interactive KUtrace)</a>" %}

{% include image.html path="/assets/images/posts/2026-10-31/kutrace/workloads/llama_full.png" width="100%" text="cudamemcpy-tuner, steady-state prefill. <a href='/assets/images/posts/2026-10-31/kutrace/htmls/workloads/llama_full.html' target='_blank'>(View interactive KUtrace)</a>" %}

{% include image.html path="/assets/images/posts/2026-10-31/kutrace/workloads/llama_w16_1M_16M.png" width="100%" text="cudamemcpy-tuner, w16 table applied only to 1M–16M copies, steady-state prefill. <a href='/assets/images/posts/2026-10-31/kutrace/htmls/workloads/llama_w16_1M_16M.html' target='_blank'>(View interactive KUtrace)</a>" %}

</details>

<details markdown="1" style="font-size: 1.2em; margin: 1em 0;">
<summary style="cursor: pointer; font-weight: bold;">CDF of pageable/memory copies in the workload</summary>

<details markdown="1" style="margin: 1em 0;">
<summary style="cursor: pointer; font-weight: bold;">RTX 3090</summary>

{% include image.html path="/assets/images/posts/2026-10-31/cdfs/rtx3090/tensors-torch.svg" width="70%" text="PyTorch tensor .to(cuda) / .cpu() on the RTX 3090: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/rtx3090/tensors-jax.svg" width="70%" text="JAX device_put / np.asarray on the RTX 3090: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/rtx3090/hf-load.svg" width="70%" text="Hugging Face model load to GPU (Qwen3-4B) on the RTX 3090: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/rtx3090/hf-offload.svg" width="70%" text="HF offloaded inference (Qwen3-4B) on the RTX 3090: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/rtx3090/llama-load-mmap.svg" width="70%" text="llama.cpp load, Qwen3.8-27B Q4_K_XL 17.6 GB (mmap) on the RTX 3090: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/rtx3090/llama-load-nommap.svg" width="70%" text="llama.cpp load, Qwen3.8-27B Q4_K_XL 17.6 GB (no mmap) on the RTX 3090: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/rtx3090/llama-moe-prefill.svg" width="70%" text="llama.cpp MoE prefill, Qwen3.6-35B-A3B (experts on CPU) on the RTX 3090: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/rtx3090/vllm-startup.svg" width="70%" text="vLLM startup time, Qwen3-4B on the RTX 3090: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/rtx3090/vllm-sleep-l1.svg" width="70%" text="vLLM sleep/wake L1, Qwen3-4B on the RTX 3090: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/rtx3090/vllm-sleep-l2.svg" width="70%" text="vLLM sleep/wake L2, Qwen3-4B (weight reload) on the RTX 3090: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/rtx3090/diffusers-flux2-klein.svg" width="70%" text="FLUX.2 klein image gen, model offload on the RTX 3090: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/rtx3090/diffusers-sdxl-sequential.svg" width="70%" text="SDXL image gen, sequential offload on the RTX 3090: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/rtx3090/zimage-diffsynth.svg" width="70%" text="Z-Image (DiffSynth), low-VRAM offload on the RTX 3090: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/rtx3090/zimage-sdnext.svg" width="70%" text="Z-Image (SD.Next), balanced offload on the RTX 3090: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/rtx3090/activation-offload.svg" width="70%" text="ResNet-152 training, activations on CPU on the RTX 3090: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/rtx3090/dataloader-imagenette.svg" width="70%" text="ImageNet DataLoader (pageable) on the RTX 3090: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/rtx3090/checkpoint-async-torch.svg" width="70%" text="PyTorch async checkpoint save (DCP) on the RTX 3090: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/rtx3090/checkpoint-async-torch251.svg" width="70%" text="PyTorch 2.5 async checkpoint save (DCP) on the RTX 3090: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/rtx3090/checkpoint-save-torch251.svg" width="70%" text="PyTorch 2.5 torch.save checkpoint on the RTX 3090: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/rtx3090/checkpoint-load-torch251.svg" width="70%" text="PyTorch 2.5 torch.load checkpoint on the RTX 3090: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/rtx3090/nanogpt-resume.svg" width="70%" text="nanoGPT resume from checkpoint on the RTX 3090: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/rtx3090/sb3-atari-ppo.svg" width="70%" text="Stable-Baselines3 PPO on Atari on the RTX 3090: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/rtx3090/gs-3dgs-cpu.svg" width="70%" text="3D Gaussian Splatting, data on CPU on the RTX 3090: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/rtx3090/gs-3dgs-gpu.svg" width="70%" text="3D Gaussian Splatting, data on GPU on the RTX 3090: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/rtx3090/oceananigans-3d-output.svg" width="70%" text="Oceananigans ocean sim, 3D field output on the RTX 3090: share of bytes by copy size" %}

</details>

<details markdown="1" style="margin: 1em 0;">
<summary style="cursor: pointer; font-weight: bold;">B300</summary>

{% include image.html path="/assets/images/posts/2026-10-31/cdfs/b300/tensors-torch.svg" width="70%" text="PyTorch tensor .to(cuda) / .cpu() on the B300: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/b300/tensors-jax.svg" width="70%" text="JAX device_put / np.asarray on the B300: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/b300/hf-load.svg" width="70%" text="Hugging Face model load to GPU (Qwen3-4B) on the B300: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/b300/hf-offload.svg" width="70%" text="HF offloaded inference (Qwen3-4B) on the B300: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/b300/llama-load-mmap.svg" width="70%" text="llama.cpp load, Qwen3.8-27B Q4_K_XL 17.6 GB (mmap) on the B300: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/b300/llama-load-nommap.svg" width="70%" text="llama.cpp load, Qwen3.8-27B Q4_K_XL 17.6 GB (no mmap) on the B300: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/b300/llama-moe-prefill.svg" width="70%" text="llama.cpp MoE prefill, Qwen3.6-35B-A3B (experts on CPU) on the B300: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/b300/vllm-startup-cold.svg" width="70%" text="vLLM startup time, Qwen3.5-9B (first start, no compiled cache) on the B300: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/b300/vllm-startup-warm.svg" width="70%" text="vLLM startup time, Qwen3.5-9B on the B300: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/b300/vllm-sleep-l1.svg" width="70%" text="vLLM sleep/wake L1, Qwen3.5-9B on the B300: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/b300/vllm-sleep-l2.svg" width="70%" text="vLLM sleep/wake L2, Qwen3.5-9B (weight reload) on the B300: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/b300/diffusers-flux2-klein.svg" width="70%" text="FLUX.2 klein image gen, model offload on the B300: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/b300/diffusers-flux2-klein-group.svg" width="70%" text="FLUX.2 klein image gen, group offload on the B300: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/b300/diffusers-sdxl-sequential.svg" width="70%" text="SDXL image gen, sequential offload on the B300: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/b300/zimage-diffsynth.svg" width="70%" text="Z-Image (DiffSynth), low-VRAM offload on the B300: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/b300/activation-offload.svg" width="70%" text="ResNet-152 training, activations on CPU on the B300: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/b300/dataloader-imagenette.svg" width="70%" text="ImageNet DataLoader (pageable) on the B300: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/b300/checkpoint-async-torch.svg" width="70%" text="PyTorch async checkpoint save (DCP) on the B300: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/b300/nanogpt-resume.svg" width="70%" text="nanoGPT resume from checkpoint on the B300: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/b300/sb3-atari-ppo.svg" width="70%" text="Stable-Baselines3 PPO on Atari on the B300: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/b300/gs-3dgs-cpu.svg" width="70%" text="3D Gaussian Splatting, data on CPU on the B300: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/b300/gs-3dgs-gpu.svg" width="70%" text="3D Gaussian Splatting, data on GPU on the B300: share of bytes by copy size" %}
{% include image.html path="/assets/images/posts/2026-10-31/cdfs/b300/oceananigans-3d-output.svg" width="70%" text="Oceananigans ocean sim, 3D field output on the B300: share of bytes by copy size" %}

</details>

</details>

## Datacenter

### Workloads

{% include image.html path="/assets/images/posts/2026-10-31/datacenter/b300-datacenter.svg" width="100%" text="Workloads for datacenter (Higher is better)" %}

*Do note that I've used relatively small models (Qwen3-4B, Qwen3.b-9B) for a b300.* Copying should take a larger portion with larger models.

Improvements:
- Async checkpointing
  - Pytorch async checkpointing improves by 6x
- Activation offloading
  - Resnet example with a 4x improvement
- Dataloading
  - data tensors (pytorch, jax) copying improves by magnitudes for large 1GB buffers (3x-5x)
  - dataloaders (ImageNet dataset) improves (1.36x)
- Sandboxing
  - vLLM/Sglang startup time (1.01x - 1.05x)
  - vLLM sleep l2 (1.96x)

<details markdown="1" style="font-size: 1.2em; margin: 1em 0;">
<summary style="cursor: pointer; font-weight: bold;">Other machines (5090, B300)</summary>

{% include image.html path="/assets/images/posts/2026-10-31/datacenter/rtx3090-datacenter.svg" width="100%" text="Workloads for datacenter (Higher is better)" %}
{% include image.html path="/assets/images/posts/2026-10-31/datacenter/rtx5090-xeon-datacenter.svg" width="100%" text="Workloads for datacenter (Higher is better)" %}
{% include image.html path="/assets/images/posts/2026-10-31/datacenter/rtx5090-ryzen-datacenter.svg" width="100%" text="Workloads for datacenter (Higher is better)" %}
{% include image.html path="/assets/images/posts/2026-10-31/datacenter/b300-datacenter.svg" width="100%" text="Workloads for datacenter (Higher is better)" %}

</details>

### Cost analysis

I'll present a very very *rough* estimate of cost savings for a datacenter for inference and RL<span class="sidenote-ref"></span><span class="sidenote">Somewhat popular workloads at this time of writing (2026)</span>. Since GPUs are so expensive, it would be nice to see how this optimization could impact cost.

Let's pull some base numbers:

- [Meta's Prometheus datacenter with ~1 million GPUs](https://engineering.fb.com/2026/10/19/data-center-engineering/inside-prometheus-meta-gigawatt-scale-supercluster/)
- [Rental price per GPU with B300 ~ $8.99 from RunPod](#money-burned)
- CMT benchmark shows 1.39x speedup (3.94 s to 2.83 s with loading a 4B model). Referencing [Fergus Finn's numbers from loading a 122B model on 8x B200](https://fergusfinn.com/blog/fast-sglang-starts/) (~117GB) with warm starts, and our speedups, we can assume a 5x speedup with our 5x speedup in copying, reducing the time from 88s to 63.2s (1.39x).

<style>
#cmt-datacenter-savings-table .normal-text {
    color: rgb(75, 85, 99);
}
</style>

{% include fancy_table.html
    px="2"
    py="2"
    padx="2"
    pady="2"
    id="cmt-datacenter-savings-table"
    show_calculations="true"
    no_scroll="true"
    headers="Event,How often,Cost today per year (32&#44;768 GPUs),Savings per year (32&#44;768 GPUs),Cost today per year (1&#44;000&#44;000 GPUs),Savings per year (1&#44;000&#44;000 GPUs),Savings %,Source"
    data="Resuming training after an interruption,Every 1.4 h to 1.6 h for a 32&#44;768-GPU job,$13.5M to $15.5M = 0.52% to 0.60% × $2.6B,$3.8M to $4.3M = 0.15% to 0.17% × $2.6B,$412M to $473M = 31 s reload × 1.5M to 1.7M GPU-hours for each second × $8.99,$115M to $133M = 8.7 s × 1.5M to 1.7M GPU-hours for each second × $8.99,28% = 8.7 s ÷ 31 s,Meta Prometheus post + model loading
    Disk based RL weight sync,Once per RL step,$77M = 3% × $2.6B,$19M = 0.73% × $2.6B,$2.4B = 3% of an RL step × 1M GPUs × 8&#44;760 h × $8.99,$573M = cost today × (1 − 1 ÷ 1.32),24% = 1 − 1 ÷ 1.32,Seer paper + my B300 benchmark
    Starting an engine on a spot machine,0.98 per machine per day,$5.7M = 195 s × 0.0011% × $2.6B,$256&#44;000 = 0.0099% × $2.6B,$175M = 195 s first start × 0.98 per day × 365 ÷ 3&#44;600 × 1M GPUs × $8.99,$7.8M = 8.7 s × 0.98 per day × 365 ÷ 3&#44;600 × 1M GPUs × $8.99,4.5% = 8.7 s ÷ 195 s,Introl + model loading
    Resuming from vLLM sleeping (level 2),1 to 5 per model per day,$240&#44;000 to $1.2M = 7.97 s × 0.0012% to 0.0058% × $2.6B,$117&#44;000 to $584&#44;000 = 0.005% to 0.023% × $2.6B,$7.3M to $36M = 7.97 s wake × 1 to 5 per day × 365 ÷ 3&#44;600 × 1M GPUs × $8.99,$3.6M to $17.8M = 3.91 s × 1 to 5 per day × 365 ÷ 3&#44;600 × 1M GPUs × $8.99,49% = 3.91 s ÷ 7.97 s,C2CServe paper + my B300 benchmark
    Async checkpointing,1 per hour (my assumption),$560&#44;000 = 0.78 s × 0.028% × $2.6B,$467&#44;000 = 0.018% × $2.6B,$17M = 0.78 s stop × 24 per day × 365 ÷ 3&#44;600 × 1M GPUs × $8.99,$14M = 0.65 s × 24 per day × 365 ÷ 3&#44;600 × 1M GPUs × $8.99,84% = 1 − 1 ÷ 6.09,PyTorch blog + my B300 benchmark
    Restarting a serving replica,0.31 per replica per day,$2.8M = 0.107% of GPU time × $2.6B,$81&#44;000 = 0.0031% × $2.6B,$84M = 0.107% of GPU time × 1M GPUs × 8&#44;760 h × $8.99,$2.5M = 8.7 s × 0.31 per day × 365 ÷ 3&#44;600 × 1M GPUs × $8.99,2.9% = $2.5M ÷ $84M,NVIDIA Dynamo paper + model loading"
%}

<script>
document.addEventListener('DOMContentLoaded', function () {
  var links = {
    'NVIDIA Dynamo paper': 'https://arxiv.org/html/2609.25451',
    'Finn': 'https://fergusfinn.com/blog/fast-sglang-starts/',
    'Introl': 'https://introl.com/blog/spot-instances-preemptible-gpus-ai-cost-savings',
    'C2CServe paper': 'https://arxiv.org/html/2605.19481',
    'Meta Prometheus post': 'https://engineering.fb.com/2026/10/19/data-center-engineering/inside-prometheus-meta-gigawatt-scale-supercluster/',
    'PyTorch blog': 'https://pytorch.org/blog/6x-faster-async-checkpointing/',
    'Seer paper': 'https://arxiv.org/html/2511.14617'
  };
  var cells = document.querySelectorAll('#cmt-datacenter-savings-table td:last-child span');
  cells.forEach(function (span) {
    var parts = span.textContent.split(' + ');
    span.textContent = '';
    parts.forEach(function (part, i) {
      if (i > 0) span.appendChild(document.createTextNode(' + '));
      var name = Object.keys(links).find(function (k) { return part.indexOf(k) === 0; });
      if (!name) { span.appendChild(document.createTextNode(part)); return; }
      var a = document.createElement('a');
      a.href = links[name];
      a.textContent = name;
      span.appendChild(a);
      span.appendChild(document.createTextNode(part.slice(name.length)));
    });
  });
});
</script>

<style>
.__basic-table .normal-text {
    color: rgb(75, 85, 99);
}
</style>

#### Resuming Training After Interruption

From meta's blog post, it mentions "a 32,768 active-GPU training run" and has "an overall wall-clock mean time between interruptions (MTBI) of ~47k GPU hours” and improved “to more than 54K GPU hours". This means that an interruption happens on average ~1.4 - ~1.6 hours on the ~32k gpus.

{% include fancy_table.html
    px="2"
    py="2"
    padx="2"
    pady="2"
    id="cmt-cost-train-rule"
    show_calculations="true"
    no_scroll="true"
    headers="Meta's Prometheus,Value"
    data="Time between interruptions of a 32&#44;768-GPU job,1.4 h to 1.6 h = 47&#44;000 to 54&#44;000 GPU-hours ÷ 32&#44;768 GPUs
    Fleet cost of interrupts&#44; for each second of a restart,0.017% to 0.019% of the GPU time = 1 s ÷ (1.4 h to 1.6 h × 3&#44;600)
    The same at 1&#44;000&#44;000 GPUs,1.5M to 1.7M GPU-hours per year = 0.017% to 0.019% × 1&#44;000&#44;000 GPUs × 8&#44;760 h
    Fleet cost per year of each second in those restarts (32&#44;768 GPUs),$435&#44;000 to $500&#44;000 = 0.017% to 0.019% × $2.6B
    Fleet cost per year of each second in those restarts (1&#44;000&#44;000 GPUs),$13M to $15M = 0.017% to 0.019% × $78.8B"
%}

With loading a 117GB model, we can save 0.15-0.17% of the fleet.

{% include fancy_table.html
    px="2"
    py="2"
    padx="2"
    pady="2"
    id="cmt-cost-train-cases"
    show_calculations="true"
    no_scroll="true"
    headers="Checkpoint reloaded on each GPU,Fleet,Fleet cost of the reload,Optimization %,Fleet cost savings,GPU-hours per year,Fleet cost savings per year"
    data="117 GB model,32&#44;768 GPUs,0.52% to 0.60% = 31 s × 0.017% to 0.019%,28% = 1 − 1 ÷ 1.39,0.15% to 0.17% = 8.7 s × 0.017% to 0.019%,0.42M to 0.48M = 0.15% to 0.17% × 32&#44;768 GPUs × 8&#44;760 h,$3.8M to $4.3M = 0.15% to 0.17% × $2.6B
    117 GB model,1&#44;000&#44;000 GPUs,0.52% to 0.60% = 31 s × 0.017% to 0.019%,28% = 1 − 1 ÷ 1.39,0.15% to 0.17% = 8.7 s × 0.017% to 0.019%,13M to 15M = 8.7 s × 1.5M to 1.7M GPU-hours,$115M to $133M = 13M to 15M GPU-hours × $8.99"
%}

#### Disk based RL Weight Sync

In Reinforcement Learning for LLMs, the trainer's weights need to be synced with the trainer workloads. This means there is a constant one time copy of trainer weights. The [Seer paper](https://arxiv.org/abs/2511.14617) from Moonshot AI shows a table of weight updates. For example, 3% of the time is spent in updating weights for training Kimi-K2. If the checkpoint is written in a distributed filesystem, disk sync is performed using pageable copies. For example, an RL framework, [AReal](https://github.com/areal-project/areal) calls SGLang’s `/update_weights_from_disk`. Our microbenchmark shows a `1.32x` improvement. Moonshot reports 3% of time spent is in weight update syncing for Kimi-K2.

We can see a 0.73% in fleet savings.

{% include fancy_table.html
    px="2"
    py="2"
    padx="2"
    pady="2"
    id="cmt-cost-rl-cases"
    show_calculations="true"
    no_scroll="true"
    headers="Model synced after each RL step,Fleet,Fleet cost of the sync,Optimization %,Fleet cost savings,GPU-hours per year,Fleet cost savings per year"
    data="1 TB (Kimi-K2),32&#44;768 GPUs,3%,24% = 1 − 1 ÷ 1.32,0.73% = 3% × (1 − 1 ÷ 1.32),2.1M = 0.73% × 32&#44;768 GPUs × 8&#44;760 h,$19M = 0.73% × $2.6B
    1 TB (Kimi-K2),1&#44;000&#44;000 GPUs,3%,24% = 1 − 1 ÷ 1.32,0.73% = 3% × (1 − 1 ÷ 1.32),64M = 0.73% × 1&#44;000&#44;000 GPUs × 8&#44;760 h,$573M = 0.73% × $78.8B"
%}

<details markdown="1" style="font-size: 1.2em; margin: 1em 0;">
<summary style="cursor: pointer; font-weight: bold;">Expand to see the rest</summary>

#### Starting vLLM/Sglang engine for Spot Instances

[Introl](https://introl.com/blog/spot-instances-preemptible-gpus-ai-cost-savings), shows an interruption rate of 2.3% per hour for A100 and 4.1% per hour for H100 machines using spot instances. Using the same 117GB model loading, we can get a 0.01% in fleet savings, whic isn't too much.

{% include fancy_table.html
    px="2"
    py="2"
    padx="2"
    pady="2"
    id="cmt-cost-spot-cases"
    show_calculations="true"
    no_scroll="true"
    headers="Model that starts,Fleet,Fleet cost of the load,Optimization %,Fleet cost savings,GPU-hours per year,Fleet cost savings per year"
    data="117 GB (Qwen3.5-122B-A10B-FP8),32&#44;768 GPUs,0.035% = 31 s × 0.0011%,28% = 1 − 1 ÷ 1.39,0.0099% = 8.7 s × 0.0011%,28&#44;000 = 0.0099% × 32&#44;768 GPUs × 8&#44;760 h,$256&#44;000 = 0.0099% × $2.6B
    117 GB (Qwen3.5-122B-A10B-FP8),1&#44;000&#44;000 GPUs,0.035% = 31 s × 0.0011%,28% = 1 − 1 ÷ 1.39,0.0099% = 8.7 s × 0.0011%,0.87M = 0.0099% × 1&#44;000&#44;000 GPUs × 8&#44;760 h,$7.8M = 0.0099% × $78.8B"
%}

#### Resuming from vLLM sleeping

[C2CServe paper](https://arxiv.org/html/2605.19481) states that "the median active model is idle for 96% of observed hours". This means that a model that is active in 4% of hours is active ~1 hour a day. Let's vary this from 1-5 times per day.

{% include fancy_table.html
    px="2"
    py="2"
    padx="2"
    pady="2"
    id="cmt-cost-sleep-rule"
    show_calculations="true"
    no_scroll="true"
    headers="Wake from vLLM sleep level 2,Value"
    data="Wakes per model per day,1 to 5
    Fleet cost of the wakes&#44; for each second of a wake,0.0012% to 0.0058% of the GPU time = 1 s × 1 to 5 per day ÷ 86&#44;400 s
    The same at 1&#44;000&#44;000 GPUs,101&#44;000 to 507&#44;000 GPU-hours per year = 0.0012% to 0.0058% × 1&#44;000&#44;000 GPUs × 8&#44;760 h
    Fleet cost per year of each second in those wakes (1&#44;000&#44;000 GPUs),$0.9M to $4.6M = 0.0012% to 0.0058% × $78.8B"
%}

Referencing our speedup of 1.96x for vllm sleep l2, we get a 0.005% to 0.02% reduction in fleet cost.

{% include fancy_table.html
    px="2"
    py="2"
    padx="2"
    pady="2"
    id="cmt-cost-sleep-cases"
    show_calculations="true"
    no_scroll="true"
    headers="Model that wakes,Fleet,Fleet cost of the wake,Fleet cost savings,GPU-hours per year,Fleet cost savings per year"
    data="A 9B model vLLM sleep l2,32&#44;768 GPUs,0.009% to 0.046% of the fleet cost = 7.97 s × 0.0012% to 0.0058%,0.005% to 0.023% of the fleet cost = 3.9 s × 0.0012% to 0.0058%,13&#44;000 to 65&#44;000 = 0.005% to 0.023% × 32&#44;768 GPUs × 8&#44;760 h,$117&#44;000 to $584&#44;000 = 0.005% to 0.023% × $2.6B
    A 9B model vLLM sleep l2,1&#44;000&#44;000 GPUs,0.009% to 0.046% of the fleet cost = 7.97 s × 0.0012% to 0.0058%,0.005% to 0.023% of the fleet cost = 3.9 s × 0.0012% to 0.0058%,0.4M to 2.0M = 0.005% to 0.023% × 1&#44;000&#44;000 GPUs × 8&#44;760 h,$3.6M to $17.8M = 0.005% to 0.023% × $78.8B"
%}

#### Async checkpointing

A [PyTorch blog](https://pytorch.org/blog/6x-faster-async-checkpointing/) reports a stop of 0.78 s for each checkpoint of Llama3-70B (~140GB). With our optimization of 6.09x for pytorch DCP async checkpointing, let's say an hour per checkpoint, we can see a 0.018% saving.

{% include fancy_table.html
    px="2"
    py="2"
    padx="2"
    pady="2"
    id="cmt-cost-async-rule"
    show_calculations="true"
    no_scroll="true"
    headers="Async checkpoint save,Value"
    data="Checkpoints per day (my assumption),24 = 1 per hour
    Fleet cost of the checkpoints&#44; for each second of a stop,0.028% of the GPU time = 1 s × 24 per day ÷ 86&#44;400 s
    The same at 1&#44;000&#44;000 GPUs,2.4M GPU-hours per year = 0.028% × 1&#44;000&#44;000 GPUs × 8&#44;760 h
    Fleet cost per year of each second in those stops (1&#44;000&#44;000 GPUs),$22M = 0.028% × $78.8B"
%}

Every second cut from a stop is worth 2.4M GPU-hours a year at this size. This is the breakdown for the stop that the PyTorch blog reports:

{% include fancy_table.html
    px="2"
    py="2"
    padx="2"
    pady="2"
    id="cmt-cost-sleep-cases2"
    show_calculations="true"
    no_scroll="true"
    headers="Model that wakes,Fleet,Fleet cost of the wake,Optimization %,Fleet cost savings,GPU-hours per year,Fleet cost savings per year"
    data="A 9B model on one GPU (my B300 benchmark),32&#44;768 GPUs,0.009% to 0.046% = 7.97 s × 0.0012% to 0.0058%,49% = 1 − 4.06 s ÷ 7.97 s,0.005% to 0.023% = 3.9 s × 0.0012% to 0.0058%,13&#44;000 to 65&#44;000 = 0.005% to 0.023% × 32&#44;768 GPUs × 8&#44;760 h,$117&#44;000 to $584&#44;000 = 0.005% to 0.023% × $2.6B
    A 9B model on one GPU (my B300 benchmark),1&#44;000&#44;000 GPUs,0.009% to 0.046% = 7.97 s × 0.0012% to 0.0058%,49% = 1 − 4.06 s ÷ 7.97 s,0.005% to 0.023% = 3.9 s × 0.0012% to 0.0058%,0.4M to 2.0M = 0.005% to 0.023% × 1&#44;000&#44;000 GPUs × 8&#44;760 h,$3.6M to $17.8M = 0.005% to 0.023% × $78.8B"
%}

</details>

# To conclude

GPUs are incredibly expensive pieces of hardware. I wish I could have ran this on more types of machines, but alas, I'm not made out of money. I hope that other people are interested in this project and are willing to share their results with me through raising it as a [git PR](TODO), where the results show up on [cudamemcpy.com](cudamemcpy.com) and can be used by other users with a similar setup.

I didn't run with big models on the single B300 nor did in even run a 8xB300 node. This would haven taken much longer to run and I would have burned way more money. However, this would have been more representative of a dataceneter workload. 

## Weird things with workloads

Running on vastai and runpod has weird artifacts. At one point, a 5090 was not accepting any CURL commands. A B300 has lower CPU bandwidth because of a noisy neighbor.

The run with the Core Ultra 9 285K has two interesting results. There's unmatching HtoD and DtoH pinned copy bandwidth (~54 GB/s HtoD vs ~24 GB/s DtoH). The second is using P cores only could have a ~1.3x - 1.4x improvement (show in this example, with the ranges between 16MB and 1GB). 

{% include image.html path="/assets/images/posts/2026-10-31/microbenchmarks/rtx5090-core-ultra-both-pinned-zoom-pcores.svg" width="100%" text="RTX 5090 + Core Ultra: copy bandwidth in both directions" %}

## Other GPU support

AMD can be optimized as well in a similar fashion, I don't have AMD cards. [In their documentation](https://rocm.docs.amd.com/projects/HIP/en/latest/how-to/hip_runtime_api/memory_management/host_memory.html), it states "pinned memory instead of pageable memory on the host can lead to a three times improvement in bandwidth". I have seen this result in the default NVIDIA cudamemcpy runs.

Here's the general area of code to change (at this time of writing). [DmaBlitManager::hsaCopyStagedOrPinned](https://github.com/ROCm/clr/blob/rocm-7.2.0/rocclr/device/rocm/rocblit.cpp#L691) performs pageable copies.

I would be interested in how copies go through GH200/GB300 machines, where transfers do not go through PCIe. 

## Multi-GPU

I do not have funds to rent a full 8xB300 node. CPU copying may become a bottleneck.

## Money burned

{% include image.html path="/assets/images/posts/2026-10-31/other/vast-latest-redacted.png" width="100%" text="Vast.ai billing for the 3090, 5090 and A100 machines" %}

{% include image.html path="/assets/images/posts/2026-10-31/other/runpod-b300-2.png" width="100%" text="Runpod billing for the B300 node" %}

# Acknowledgments

Thanks to [Chirag Shetty](https://www.chiragshetty.com/) for giving valuable feedback.

# Citation

To cite this article:

```
@article{zhu2026cudamemcpytuner,
  title = {cudamemcpy-tuner: cudaMemcpying 5x faster on a B300},
  author = {Zhu, Henry},
  journal = {maknee.github.io},
  year = {2026},
  month = {November},
  url = "https://maknee.github.io/blog/2026/CudaMemcpy/"
}
````
