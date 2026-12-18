# MI25_Qwen3.8_Flash_Build
2x MI25, Qwen3.8 Flash Next IQ3_S build
See Strata-MI25-SETUP, I'm just a broke dude, with a couple of MI25's I flashed to WX 9100's that wanted to run some local AI models but missed the boat on cheap GPUs. I'd call anything 20-25 Tokens+ Usable for light and medium use. I consistently hit 30+ with this configuration on $160 worth of GPU's as of 11/25/2026. 

Shoutout to nerdoc & jonathanmajh for tinkering with a fork that would make this work! ref https://github.com/Niko1221/Strata/issues/4982 where I first stumbled across tinkering with it.

Same model on one of the MI25s, next to the two-card run: [bench/README.md](bench/README.md). One card still lands in the mid-20s tok/s. Two cards stay around 30.

On 2026-12-05 the CPU became a Xeon E5-2697 v4 (18 cores / 36 threads; the earlier reports used an E5-2690 v3, 12 cores / 24 threads) and an Instinct MI50 32 GB was added. The new MI50 UD-IQ4_XS standard run, plus llama.cpp rounds for gpt-oss-20b and Gemma 4 E4B, are in that same bench folder.

On 2026-12-08 the two MI25s ran Qwen4-35B-A3B UD-Q4_K_XL with mi-scream. Fresh writing was 80.7 tok/s and a 38844-token read was 1314 tok/s, at the cards' 170 W cap. The report is [bench/2026-12-08-mi-scream-qwen4-ud-q4-k-xl](bench/2026-12-08-mi-scream-qwen4-ud-q4-k-xl/).

you can force 1 as well if you want see the benchmarks, the drop isn't much, very usable.
