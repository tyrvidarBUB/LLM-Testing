# MI25_Inkling2_Mini_Build
2x MI25, Inkling 2 Mini SQv2-20 build

See [INKLING-MI25-SETUP.md](INKLING-MI25-SETUP.md). Same two Instinct MI25s as the [Qwen3.8 Flash Next IQ3_S write-up](https://github.com/tyrvidarBUB/MI25_Qwen3.8_Flash_Build), flashed so they enumerate as Radeon Pro WX 9100s (Vega 10, gfx900). This is a different tree and a different model. Official Strata HIP packages do not ship gfx900, and the Qwen engine from that other repo cannot open an Inkling `.strata` pack.

The change that makes the compile succeed is one software `fdot2` in `gfx900-fdot2.patch`. Vega 10 has no `v_dot2_f32_f16`. After that, SQv2-20 loads with expert parallel across both 16 GB cards, experts stay on the GPUs, and a greedy `17*23` check returned `391`. Drafting stays off. The HIP drafter asks for a wave32 GPU, and these cards are wave64.

Leave the Qwen checkout alone. Only one of these servers can hold the MI25s at a time.
