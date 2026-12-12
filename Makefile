CLANG ?= clang
OBJCOPY ?= llvm-objcopy
OBJDUMP ?= llvm-objdump
LD := clang
SOURCE := AT90S1200.S
.PHONY: all clean disasm

all: Flash_1MB_AT90S1200.bin Flash_512KB_AT90S1200.bin

Flash_1MB_AT90S1200.o: $(SOURCE)
	$(CLANG) --target=avr -mmcu=at90s1200 -x assembler -c $< -o $@

Flash_512KB_AT90S1200.o: $(SOURCE) AT90S1200_512KB.S
	$(CLANG) --target=avr -mmcu=at90s1200 -x assembler -c AT90S1200_512KB.S -o $@

Flash_1MB_AT90S1200.elf: Flash_1MB_AT90S1200.o
	$(LD) --target=avr -fuse-ld=lld -nostdlib $< -Wl,-e,RESET -o $@

Flash_512KB_AT90S1200.elf: Flash_512KB_AT90S1200.o
	$(LD) --target=avr -fuse-ld=lld -nostdlib $< -Wl,-e,RESET -o $@

Flash_%.bin: Flash_%.elf
	$(OBJCOPY) -O binary --only-section=.text $< $@

disasm: Flash_1MB_AT90S1200.o Flash_512KB_AT90S1200.o
	$(OBJDUMP) -d --triple=avr Flash_1MB_AT90S1200.o > Flash_1MB_AT90S1200.disasm.txt
	$(OBJDUMP) -d --triple=avr Flash_512KB_AT90S1200.o > Flash_512KB_AT90S1200.disasm.txt

clean:
	rm -f Flash_*_AT90S1200.o Flash_*_AT90S1200.elf Flash_*_AT90S1200.bin Flash_1MB_AT90S1200.disasm.txt Flash_512KB_AT90S1200.disasm.txt
