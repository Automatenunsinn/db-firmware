/*
 * AT90S1200 companion-controller firmware, reverse-engineered from the flash image.
 *
 * The AVR supervises an MC68331/CPU32 target and bit-bangs Background Debug Mode
 * (BDM).  It initializes target registers, verifies the target bootstrap image,
 * and, if verification fails, streams the bootstrap payload stored in the AVR
 * EEPROM into MC68331 memory over BDM.  After verification it restores captured
 * CPU register values and issues BDM GO so the target can execute the bootstrap.
 *
 * Recovered register conventions:
 *   r31       BDM software state/flags
 *   r19       AT90S1200 EEPROM byte address (auto-incremented)
 *   r22:r23  high 16 bits of a BDM value / command parameters
 *   r24:r17  low 16 bits of a BDM value / command parameters
 *   r26:r27  BDM receive shift/result word
 *   r29:r30  BDM transmit shift word
 *
 * AT90S1200 I/O addresses used heavily below:
 *   0x10 PIND   0x11 DDRD   0x12 PORTD
 *   0x16 PINB   0x17 DDRB   0x18 PORTB
 *   0x1c EECR   0x1d EEDR   0x1e EEAR
 *
 * BDM command encodings line up with include/bdm.h:
 *   0x18xx WRITE, 0x19xx READ, 0x1cxx FILL, 0x1dxx DUMP,
 *   0x20xx CPU-register write, 0x24xx system-register write, 0x0c00 GO.
 */


.ifndef FLASH_512KB
.set FLASH_512KB, 0
.endif

/* AVR I/O register addresses. */
.set IO_PIND,  0x10
.set IO_DDRD,  0x11
.set IO_PORTD, 0x12
.set IO_PINB,  0x16
.set IO_DDRB,  0x17
.set IO_PORTB, 0x18
.set IO_EECR,  0x1c
.set IO_EEDR,  0x1d
.set IO_EEAR,  0x1e
.set IO_SREG,  0x3f
.set IO_REG08, 0x08
.set IO_REG21, 0x21
.set IO_REG33, 0x33
.set IO_REG35, 0x35
.set IO_REG39, 0x39
.set IO_REG3B, 0x3b

    .section .text,"ax",@progbits
    .global RESET


RESET:
    /* Reset vector: enter the MC68331 supervisor/bootstrap state machine. */
    rjmp	main_loop

INT0:
    rjmp	int0_handler

TIMER0_OVF:
    rjmp	timer0_ovf_handler

ANA_COMP:
    rjmp	analog_comp_handler

restore_idle_io:
    /* Restore BDM-facing GPIOs to the idle/safe direction state. */
    ldi	r30, 0x4
    out	IO_DDRB, r30
    ldi	r30, 0x0
    out	IO_DDRD, r30
    cbi	IO_PORTB, 0x6
    ret

clear_bdm_high_word:
    ldi	r22, 0x0
    ldi	r23, 0x0
    ret

clear_bdm_low_word:
    ldi	r24, 0x0
    ldi	r17, 0x0
    ret

wait_bdm_dso_low:
    /* Poll the BDM response pin briefly; T remains set on timeout/busy. */
    ldi	r28, 0x14
    set

.L0024:
    dec	r28
    breq	.L002e
    sbic	IO_PINB, 0x3
    rjmp	.L0024
    clt

.L002e:
    ret

bdm_begin_serial_word:
    /* Begin a BDM serial word and sample the target response/status bit. */
    cbi	IO_PORTB, 0x6
    cbi	IO_PORTB, 0x7
    in	r30, IO_PINB
    bst	r30, 0x3
    sbi	IO_PORTB, 0x6
    ret

eeprom_read_dword:
    /* Read four sequential EEPROM bytes into the 32-bit BDM value registers. */
    rcall	eeprom_read_next_byte
    in	r22, IO_EEDR
    rcall	eeprom_read_next_byte
    in	r23, IO_EEDR

eeprom_read_word:
    /* Read two sequential EEPROM bytes into r24:r17. */
    rcall	eeprom_read_next_byte
    in	r24, IO_EEDR
    rcall	eeprom_read_next_byte
    in	r17, IO_EEDR
    ret

eeprom_read_next_byte:
    /* Wait for EEPROM idle, read EEAR=r19, then advance the EEPROM pointer. */
    sbic	IO_EECR, 0x1
    rjmp	eeprom_read_next_byte
    out	IO_EEAR, r19
    sbi	IO_EECR, 0x0
    inc	r19
    ret

bdm_dump_word:
    /* BDM DUMP.W (0x1d40): fetch the next target-memory word into r26:r27. */
    sbrc	r31, 0x4
    rjmp	.L006a

.L005e:
    rcall	bdm_begin_serial_word
    ldi	r29, 0x1d
    ldi	r30, 0x40
    rcall	bdm_shift_word
    rcall	bdm_wait_ready
    brts	.L005e

.L006a:
    ret

bdm_fill_long_bootstrap_word:
    ldi	r23, 0x70

bdm_fill_long:
    /* BDM FILL.L (0x1c80), followed by a 32-bit payload. */
    sbrc	r31, 0x4
    rjmp	.L007a
    rcall	bdm_begin_serial_word
    ldi	r29, 0x1c
    ldi	r30, 0x80
    rcall	bdm_shift_word

.L007a:
    rjmp	bdm_send_value

clear_bdm_dword:
    rcall	clear_bdm_low_word

send_zero_extended_bdm_value:
    rcall	clear_bdm_high_word
    rjmp	bdm_send_value

load_sim_register_address:
    /* Form 0x00fffaXX, the MC68331 SIM register window, with XX in r17. */
    ldi	r22, 0x0
    ldi	r23, 0xff
    ldi	r24, 0xfa

bdm_send_dword:
    ori	r31, 0x20

bdm_send_value:
    ori	r31, 0x4

.L008c:
    sbrc	r31, 0x4
    rjmp	.L00ac

.L0090:
    rcall	bdm_begin_serial_word
    mov	r29, r22
    mov	r30, r23
    rcall	bdm_shift_word
    sbrc	r31, 0x2
    rjmp	.L00a0
    rcall	bdm_wait_ready
    brts	.L0090

.L00a0:
    sbrs	r31, 0x2
    rjmp	.L00ac
    andi	r31, 0xfb
    mov	r22, r24
    mov	r23, r17
    rjmp	.L008c

.L00ac:
    andi	r31, 0x9f
    ret

bdm_write_cpu_register:
    /* Form a 0x20xx CPU-register write command; caller supplies the selector. */
    ldi	r22, 0x20
    rjmp	bdm_send_command_no_wait

bdm_write_system_register:
    /* Form a 0x24xx system-register write command (RSR/SFC/DFC/etc.). */
    ldi	r22, 0x24
    rjmp	bdm_send_command_no_wait

bdm_read_word:
    /* Send BDM READ.W command 0x1940. */
    ldi	r22, 0x19
    ldi	r23, 0x40
    rjmp	bdm_send_command_no_wait

bdm_write_word:
    /* Send BDM WRITE.W command 0x1840. */
    ldi	r23, 0x40
    rjmp	.L00c4

bdm_write_long:
    /* Send BDM WRITE.L command 0x1880. */
    ldi	r23, 0x80

.L00c4:
    ldi	r22, 0x18

bdm_send_command_no_wait:
    ori	r31, 0x20

bdm_send_command:
    sbrc	r31, 0x4
    rjmp	.L00d8

.L00cc:
    rcall	bdm_begin_serial_word
    mov	r29, r22
    mov	r30, r23
    rcall	bdm_shift_word
    rcall	bdm_wait_ready
    brts	.L00cc

.L00d8:
    andi	r31, 0x9f
    ret

bdm_wait_ready:
    clt
    sbrc	r31, 0x5
    rjmp	.L00ec
    cli
    rcall	wait_bdm_dso_low
    brtc	.L00ea
    ori	r31, 0x10

.L00ea:
    sei

.L00ec:
    ret

bdm_shift_word:
    /* Bit-bang one 16-bit BDM transfer while shifting the reply into r26:r27. */
    ori	r31, 0x8

.L00f0:
    ldi	r28, 0x8

.L00f2:
    cbi	IO_PORTB, 0x6
    sec
    sbis	IO_PINB, 0x3
    clc
    rol	r27
    rol	r29
    brlo	.+4
    cbi	IO_PORTB, 0x7
    rjmp	.L0106
    sbi	IO_PORTB, 0x7

.L0106:
    dec	r28
    sbi	IO_PORTB, 0x6
    brne	.L00f2
    sbrs	r31, 0x3
    rjmp	.L0118
    andi	r31, 0xf7
    mov	r29, r30
    mov	r26, r27
    rjmp	.L00f0

.L0118:
    /* Some BDM transactions keep the data direction asserted until cleanup. */
    sbrc	r31, 0x6
    cbi	IO_DDRB, 0x7
    ret

delay_long:
    ldi	r30, 0x64
    clr	r20

.L0122:
    dec	r20
    nop
    brne	.L0122
    dec	r30
    brne	.L0122
    ret

capture_4_serial_bits:
    ldi	r28, 0x4
    rjmp	.L0134

capture_8_serial_bits:
    ldi	r28, 0x8

.L0134:
    sbi	IO_PORTD, 0x6
    rcall	clear_bdm_high_word
    in	r30, IO_PIND
    ror	r30
    cbi	IO_PORTD, 0x6
    ror	r27
    dec	r28
    brne	.L0134
    ret

power_down_or_sleep:
    ldi	r30, 0x0
    out	IO_DDRB, r30
    out	IO_PORTB, r30
    out	IO_REG08, r30
    out	IO_REG39, r30
    out	IO_DDRD, r30
    ldi	r30, 0xc
    out	IO_PORTD, r30
    rcall	delay_long
    sbic	IO_PIND, 0x3
    rjmp	arm_wake_interrupt_and_sleep
    ldi	r30, 0xf
    out	IO_REG21, r30
    ldi	r30, 0x30
    out	IO_REG35, r30
    sleep
    rjmp	main_loop

arm_wake_interrupt_and_sleep:
    ldi	r30, 0x7
    out	IO_REG21, r30
    ldi	r30, 0x30
    out	IO_REG35, r30
    ldi	r30, 0x40
    out	IO_REG3B, r30
    sleep
    nop

main_loop:
    /* Begin or redo MC68331 bring-up when target/power-good inputs permit it. */
    sei
    sbis	IO_PINB, 0x6
    rjmp	power_down_or_sleep
    ldi	r30, 0x5
    out	IO_REG33, r30
    ldi	r30, 0x2
    out	IO_REG39, r30
    ldi	r18, 0x1e
    ldi	r30, 0x13
    out	IO_REG08, r30
    sbi	IO_REG08, 0x3
    andi	r31, 0x83
    ldi	r30, 0x64
    out	IO_DDRB, r30
    sbi	IO_PORTB, 0x2
    rcall	delay_long
    ldi	r30, 0xd
    out	IO_PORTD, r30
    wdr
    ldi	r30, 0xf
    out	IO_REG21, r30
    rcall	delay_long
    cbi	IO_DDRB, 0x5
    rcall	clear_bdm_high_word

wait_target_ready_1:
    sbis	IO_PINB, 0x5
    rjmp	wait_target_ready_1

wait_target_ready_2:
    sbis	IO_PINB, 0x4
    rjmp	wait_target_ready_2
    sbi	IO_DDRB, 0x7
    cbi	IO_PORTB, 0x2
    ldi	r23, 0x8b
    rcall	bdm_write_system_register
    ldi	r22, 0x27
    ldi	r23, 0x0
    ldi	r24, 0x27
    ldi	r17, 0x0
    rcall	bdm_send_value
    ldi	r23, 0x8e
    rcall	bdm_write_system_register
    ldi	r24, 0x0
    ldi	r17, 0x5
    rcall	send_zero_extended_bdm_value
    ldi	r23, 0x8f
    rcall	bdm_write_system_register
    rcall	send_zero_extended_bdm_value
    rcall	bdm_write_word
    ldi	r17, 0x0
    rcall	load_sim_register_address
    ldi	r22, 0x40
    ldi	r23, 0xcf
    rcall	bdm_send_command
    rcall	bdm_write_word
    ldi	r17, 0x4
    rcall	load_sim_register_address
    ldi	r22, 0x7f
    ldi	r23, 0x3
    rcall	bdm_send_command
    rcall	bdm_write_word
    ldi	r17, 0x20
    rcall	load_sim_register_address
    ldi	r22, 0x0
    ldi	r23, 0x4c
    rcall	bdm_send_command
    rcall	bdm_write_word
    ldi	r17, 0x44
    rcall	load_sim_register_address
    ldi	r22, 0x3f
    ldi	r23, 0xff
    rcall	bdm_send_command
    ldi	r22, 0x3
    ldi	r23, 0xff
    ldi	r24, 0x0
    ldi	r17, 0x5
    rcall	bdm_fill_long
    ldi	r22, 0x6c
    ldi	r24, 0x4
    rcall	bdm_fill_long_bootstrap_word
    ldi	r22, 0x54
    rcall	bdm_fill_long_bootstrap_word
    ldi	r22, 0x34
    rcall	bdm_fill_long_bootstrap_word
    ldi	r22, 0x6c
    ldi	r24, 0x0
    rcall	bdm_fill_long_bootstrap_word
    ldi	r22, 0x54
    rcall	bdm_fill_long_bootstrap_word
    ldi	r22, 0x34
    rcall	bdm_fill_long_bootstrap_word

verify_target_bootstrap:
    /* Checksum the target bootstrap region using repeated BDM DUMP.W reads. */
    /* Start at target bootstrap address 0x00ffccda; four outer groups of 256 words. */
    rcall	bdm_read_word
    rcall	clear_bdm_dword
    ldi	r16, 0xda
    ldi	r17, 0xff
    ldi	r24, 0xcc
    /* Expected checksum accumulator seeds; zero result means target image is valid. */
    ldi	r19, 0xf7
    ldi	r21, 0x4
    clr	r20

checksum_target_bootstrap:
    rcall	bdm_dump_word
    add	r16, r27
    adc	r17, r26
    rcall	bdm_dump_word
    add	r24, r27
    adc	r19, r26
    dec	r20
    brne	checksum_target_bootstrap
    dec	r21
    brne	checksum_target_bootstrap
    or	r16, r17
    or	r16, r24
    brne	bootstrap_mismatch
    rjmp	bootstrap_verified

bootstrap_mismatch:
    /* Target image is wrong: program the bootstrap stored in AVR EEPROM. */
    rcall	bdm_write_long
    rcall	clear_bdm_high_word
    rcall	clear_bdm_low_word
    rcall	bdm_send_dword
    ldi	r23, 0x8
    rcall	bdm_send_value
    rcall	clear_bdm_high_word
    ldi	r24, 0x4
    ldi	r17, 0x8
    rcall	bdm_fill_long
    ldi	r21, 0xfe

prime_target_fill:
    rcall	clear_bdm_high_word
    ldi	r24, 0xf
    ldi	r17, 0xfe
    rcall	bdm_fill_long
    dec	r21
    brne	prime_target_fill

program_bootstrap_chunk:
    /* Stream EEPROM bytes to target memory, then read them back for verification. */
    rcall	bdm_write_long
    rcall	clear_bdm_high_word
    ldi	r24, 0xf
    ldi	r17, 0xc0
    rcall	bdm_send_dword
    ldi	r19, 0x0
    rcall	eeprom_read_dword
    rcall	bdm_send_value

write_bootstrap_chunk:
    rcall	eeprom_read_dword
    rcall	bdm_fill_long
    cpi	r19, 0x40
    brne	write_bootstrap_chunk
    rcall	bdm_read_word
    ldi	r24, 0xf
    ldi	r17, 0xc0
    rcall	send_zero_extended_bdm_value
    ldi	r19, 0x0

verify_bootstrap_chunk:
    rcall	eeprom_read_word
    rcall	bdm_dump_word
    cp	r24, r26
    brne	program_bootstrap_chunk
    cp	r17, r27
    brne	program_bootstrap_chunk
    cpi	r19, 0x40
    brne	verify_bootstrap_chunk

finish_bootstrap_programming:
    ldi	r23, 0x8d
    rcall	bdm_write_system_register
    ldi	r22, 0x0
    ldi	r23, 0x8
    rcall	clear_bdm_low_word
    rcall	bdm_send_value
    ldi	r23, 0x80
    rcall	bdm_write_system_register
    ldi	r24, 0xf
    ldi	r17, 0xc0
    rcall	send_zero_extended_bdm_value
    rcall	clear_bdm_high_word
    rcall	bdm_send_command
    ori	r31, 0x40
    ldi	r22, 0xc
    rcall	bdm_send_command_no_wait
    rcall	restore_idle_io

wait_for_target_after_program:
    wdr
    sbis	IO_PINB, 0x6
    rjmp	power_down_or_sleep
    sbis	IO_PINB, 0x4
    rjmp	wait_for_target_after_program
    sbi	IO_DDRB, 0x7
    sbi	IO_DDRB, 0x6
    ldi	r22, 0x21
    ldi	r23, 0x80
    rcall	bdm_send_command_no_wait
    rcall	clear_bdm_dword
    andi	r27, 0xf
    brne	finish_bootstrap_programming
    rjmp	verify_target_bootstrap

bootstrap_verified:
    /* Bootstrap is valid: restore captured CPU registers and resume the MC68331. */
    ldi	r23, 0x83
    rcall	bdm_write_cpu_register
    ldi	r22, 0xd2
    ldi	r23, 0x7b
    ldi	r24, 0x71
    ldi	r17, 0x59
    rcall	bdm_send_value
    ldi	r23, 0x84
    rcall	bdm_write_cpu_register
    mov	r22, r3
    mov	r23, r2
    mov	r24, r1
    mov	r17, r0
    rcall	bdm_send_value
    ldi	r23, 0x85
    rcall	bdm_write_cpu_register
    mov	r22, r7
    mov	r23, r6
    mov	r24, r5
    mov	r17, r4
    rcall	bdm_send_value
    ldi	r23, 0x86
    rcall	bdm_write_cpu_register
    mov	r22, r11
    mov	r23, r10
    mov	r24, r9
    mov	r17, r8
    rcall	bdm_send_value
    ldi	r23, 0x87
    rcall	bdm_write_cpu_register
    mov	r22, r15
    mov	r23, r14
    mov	r24, r13
    mov	r17, r12
    rcall	bdm_send_value
    rcall	restore_idle_io
    ldi	r30, 0x64
    out	IO_DDRB, r30
    rcall	delay_long
    cbi	IO_DDRB, 0x5
    rcall	clear_bdm_high_word

wait_target_handshake:
    sbis	IO_PINB, 0x5
    rjmp	wait_target_handshake
    cbi	IO_DDRB, 0x6
    rcall	delay_long

run_monitor_loop:
    sbis	IO_PINB, 0x6
    rjmp	power_down_or_sleep
    wdr
    sbis	IO_PINB, 0x4
    rjmp	run_monitor_loop
    rjmp	main_loop

int0_handler:
    /* Capture an external serial/status frame and keep recent decoded samples. */
    sbic	IO_PIND, 0x3
    rjmp	int0_abort
    clr	r30
    out	IO_PORTD, r30
    ldi	r30, 0x70
    out	IO_DDRD, r30
    sbi	IO_PORTD, 0x5
    rcall	clear_bdm_high_word
    rcall	capture_8_serial_bits
    rcall	capture_8_serial_bits
    mov	r0, r27
    rcall	capture_8_serial_bits
    mov	r1, r27
    rcall	capture_4_serial_bits
    mov	r17, r27
    rcall	capture_8_serial_bits
    mov	r2, r27
    rcall	capture_8_serial_bits
    mov	r16, r27
    rcall	capture_8_serial_bits
    mov	r15, r27
    cbi	IO_PORTD, 0x5
    ror	r0
    bst	r16, 0x4
    bld	r0, 0x6
    bst	r15, 0x0
    bld	r0, 0x7
    bst	r16, 0x2
    bld	r1, 0x6
    bst	r16, 0x3
    bld	r1, 0x7
    bst	r16, 0x0
    bld	r2, 0x6
    bst	r16, 0x1
    bld	r2, 0x7
    cp	r2, r5
    brne	shift_capture_history
    cp	r1, r4
    breq	int0_done

shift_capture_history:
    mov	r12, r9
    mov	r13, r10
    mov	r14, r11
    mov	r9, r6
    mov	r10, r7
    mov	r11, r8
    mov	r6, r3
    mov	r7, r4
    mov	r8, r5
    mov	r3, r0
    mov	r4, r1
    mov	r5, r2

int0_done:
    ldi	r30, 0x0
    out	IO_REG3B, r30
    reti

int0_abort:
    cbi	IO_PORTB, 0x2
    rjmp	int0_done

timer0_ovf_handler:
    /* Periodic timing pulse used by the external target handshake circuitry. */
    in	r25, IO_SREG
    dec	r18
    brne	timer0_done
    sbi	IO_DDRD, 0x1
.if FLASH_512KB
    rcall	.-2782     /* 9-bit PC wraps to word address 0x0074 */
.else
    sbi	IO_PORTD, 0x1
.endif

timer0_done:
    out	IO_SREG, r25
    reti

analog_comp_handler:
    /* End the timing pulse and reload its software divider. */
.if FLASH_512KB
    rcall	.-3806     /* 9-bit PC wraps to word address 0x0077 */
.else
    cbi	IO_PORTD, 0x1
.endif
    cbi	IO_DDRD, 0x1
    ldi	r18, 0x1e
    reti

    .fill 46, 1, 0xff
