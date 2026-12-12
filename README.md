# db-firmware

AVR firmware DB.

## Main loop state machine

## AT90S1200 flash variants

`AT90S1200.S` contains the shared AVR assembly. `AT90S1200_512KB.S` selects the two instruction changes present in the 512 KB ROM dump. Build both images with `make`; this produces `Flash_1MB_AT90S1200.bin` and `Flash_512KB_AT90S1200.bin`. Use `make disasm` to emit LLVM instruction listings for both builds.

## Reverse-engineered AT90S1200 / MC68331 bootstrap

The AVR is a small MC68331 supervisor. Its EEPROM contains the bootstrap payload; the AVR does not execute that payload itself. On reset it waits for target/power-good inputs, configures the MC68331 SIM and system registers through BDM, and sends a sequence of `FILL.L` commands to establish the target bootstrap entry/setup words. It then computes a checksum over the target bootstrap region with `DUMP.W` and compares the result with the expected constants embedded in the supervisor.

A mismatch enters the repair path: EEPROM bytes are streamed through the AVR EEPROM data register, shifted over the BDM pins, written to target memory in chunks, and read back for comparison. The code retries failed chunks and returns to the checksum pass until the image is correct. The success path writes the saved CPU32 registers (D0–D7 captured by `INT0`), restores the monitor state, and releases the MC68331 with BDM `GO`.

The two interrupt handlers support this protocol: `INT0` samples an external serial/status frame and maintains a history of decoded words; `TIMER0_OVF` and `ANA_COMP` generate and terminate a periodic handshake pulse. The 512 KB ROM dump changes two timer-handler instructions to wrapped `RCALL` encodings that reach the same shared code, while the 1 MB image uses direct bit operations.

```mermaid
flowchart TD
    R[AVR reset] --> M[main_loop: wait for target/power-good]
    M --> S[Configure AVR I/O, timer, watchdog and BDM pins]
    S --> C[Configure MC68331 SIM/system registers via BDM]
    C --> F[Seed target bootstrap/setup words with FILL.L]
    F --> V[Checksum target bootstrap with repeated DUMP.W]
    V -->|checksum matches| OK[Restore captured CPU32 registers]
    V -->|mismatch| P[Read bootstrap bytes from AVR EEPROM]
    P --> W[Write bootstrap chunk via BDM WRITE/FILL]
    W --> Q[Read back chunk via BDM DUMP/READ]
    Q -->|compare fails| W
    Q -->|compare passes| V
    OK --> G[Send BDM GO / release target]
    G --> L[Monitor handshake and watchdog]
    L -->|target reset/not ready| M
    L -->|INT0 status edge| I[Capture serial/status frame]
    I --> L
    T[TIMER0_OVF] --> H[Generate periodic handshake pulse]
    A[ANA_COMP] --> J[Terminate pulse and reload divider]
    H --> L
    J --> L
    M -->|target absent| Z[Sleep/power-down]
    Z --> M
```
