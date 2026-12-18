# MI25_Bonsai_GFX900

Ternary Bonsai 2.5 27B on one Instinct MI25, through PrismML's llama.cpp fork built with HIP for gfx900.

The cards are flashed Instinct MI25s. They show up as Radeon Pro WX 9100s (Vega 10, gfx900, 16 GB HBM2). The machine, the gfx900 TheRock stack, and the other models are in [MI25_Qwen3.8_Flash_Build](https://github.com/tyrvidarBUB/MI25_Qwen3.8_Flash_Build).

Stock llama.cpp on Vulkan decoded this Q2_0 file at about 7.4 tok/s. The gfx900 HIP build decoded it at **19.9 tok/s**. A 512-token prompt processed at **112.9 tok/s**. `17*23` came back as `391`.

How to build it is in [BUILD.md](BUILD.md). The numbers are in [bench/README.md](bench/README.md). `run-bonsai-mi25-hip.sh` is the server script.

Vega 10 has no packed 8-bit integer dot and no `v_dot2_f32_f16`. This is the scalar HIP path plus rocBLAS. It is not the RDNA2 DP4A speed.
