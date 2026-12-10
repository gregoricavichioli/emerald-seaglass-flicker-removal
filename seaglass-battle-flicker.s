.syntax unified
.cpu arm7tdmi
.thumb
.text
.balign 4

@ Emerald Seaglass 3.0, MD5 fe5f3a1995ca8bb26c68b5f74360d798.
@ Wrap the graphics rebuild after send-out and at turn end.
@ STAGE_OPENING stages the opening rebuild in work RAM (v6 and v7).
@ STAGE_UNCACHED_TURNS also stages turn-end rebuilds if the OBJ cache is unavailable (v7).
.equ BATTLE_TYPE_FLAGS, 0x020002c0
.equ BATTLE_VBLANK, 0x08080c81
.equ VBLANK_CALLBACK, 0x030014c0
.equ MAIN_FLAGS, 0x030018ed
.equ OAM_BUFFER, 0x030014ec
.equ OAM, 0x07000000
.equ SPRITE_COPY_READY, 0x0203a994
.equ INTRO_REFRESH_RETURN, 0x08082c83
.equ TURN_REFRESH_RETURN, 0x0808370b
.equ BITMAP_TAIL, 0x0203acf4
.equ RESERVATION_WORDS, 10
.equ FIRST_CACHED_TILE, 0x2c0
.equ TEMPORARY_TILES, 0x06015800
.equ TEMPORARY_PALETTES, 0x06017fc0
.ifndef STAGE_OPENING
.equ INTRO_CACHE_TILE, 0x2fe
.equ INTRO_CACHE_VRAM, 0x06015fc0
.endif
.equ PANEL_PALETTES, 0x05000280
.equ CPU_FAST_SET, 0x08366d9d
.equ VBLANK_INTR_WAIT, 0x08366d71

.thumb_func
.global refresh
refresh:
.ifdef STAGE_OPENING
    @ The two ROM stubs enter at the second and third instructions.
    b dispatch_refresh
    b stage_cpu_set
    b stage_cpu_fast_set

dispatch_refresh:
.endif
    mov r2, lr
    ldr r3, =TURN_REFRESH_RETURN
    cmp r2, r3
    beq guarded_refresh
    ldr r3, =INTRO_REFRESH_RETURN
    cmp r2, r3
    bne other_refresh
.ifdef STAGE_OPENING
    b staged_refresh
.else
    b intro_refresh
.endif
other_refresh:
    b original_refresh

guarded_refresh:
    push {r4, r5, lr}
    ldr r3, =BATTLE_TYPE_FLAGS
    ldr r3, [r3]
    lsls r3, r3, #30
    bmi fallback                        @ Keep original timing for link battles.

    ldr r4, =VBLANK_CALLBACK
    ldr r3, [r4]
    ldr r0, =BATTLE_VBLANK
    cmp r3, r0
    bne fallback

    ldr r5, =MAIN_FLAGS
    ldrb r3, [r5]
    lsls r3, r3, #31
    bmi fallback

    ldr r3, =BITMAP_TAIL
    movs r2, #RESERVATION_WORDS
check_free_tiles:
    ldmia r3!, {r1}
    cmp r1, #0
    bne stage_turn
    subs r2, #1
    bne check_free_tiles

    ldr r0, =0x04000000
    ldrh r0, [r0]
    lsls r0, r0, #25
    bpl fallback
    ldr r0, =OAM_BUFFER
    bl has_compatible_panels
    cmp r0, #0
    beq stage_turn

    @ Cache the HP panel graphics used by normal single and double layouts.
    @ These layouts use 4bpp tile indices 000–121. Copy through 127.
    ldr r0, =0x06010000
    ldr r1, =TEMPORARY_TILES
    ldr r2, =0x00000940
    ldr r3, =CPU_FAST_SET
    bl call_r3
    ldr r0, =PANEL_PALETTES
    ldr r1, =TEMPORARY_PALETTES
    movs r2, #16
    ldr r3, =CPU_FAST_SET
    bl call_r3

    ldrb r0, [r5]
    movs r1, #1
    orrs r0, r1
    strb r0, [r5]
    adr r3, hold_vblank
    adds r3, #1
    str r3, [r4]

    @ Point hardware OAM at cached tiles before the original rewrites live
    @ tiles. If the current VBlank is nearly over, the next IRQ does it.
    bl remap_live_panels
    cmp r0, #0
    bne refresh_held
    ldr r3, =VBLANK_INTR_WAIT
    bl call_r3
refresh_held:
    bl original_refresh

    @ Give the game's regular animation callback time to build the new OAM.
    adr r3, finish_vblank
    adds r3, #1
    str r3, [r4]
    ldrb r0, [r5]
    movs r1, #1
    bics r0, r1
    strb r0, [r5]
    b return

fallback:
    bl original_refresh
return:
    pop {r4, r5}
    pop {r0}
    bx r0

.ifdef STAGE_UNCACHED_TURNS
stage_turn:
    @ Some battle layouts leave live sprites in the turn-end cache area.
    @ Release this hook's stack frame and use the opening's work RAM path.
    pop {r4, r5}
    pop {r0}
    mov lr, r0
    b staged_refresh
.else
.set stage_turn, fallback
.endif

.thumb_func
original_refresh:
    push {r4, r5, r6, r7, lr}
    ldr r3, =0x0800355d
    bl call_r3

    @ ResetSpriteData cleared the allocation map. Reserve the cache again
    @ before the original code allocates the rebuilt sprite graphics.
    ldr r3, =VBLANK_CALLBACK
    ldr r1, [r3]
    adr r3, hold_vblank
    adds r3, #1
    cmp r1, r3
.ifndef STAGE_OPENING
    beq reserve_for_refresh
    adr r3, intro_hold_vblank
    adds r3, #1
    cmp r1, r3
.endif
    bne continue_refresh
.ifndef STAGE_OPENING
reserve_for_refresh:
.endif
    movs r0, #0
    mvns r0, r0
    bl set_tile_reservation
continue_refresh:
    ldr r3, =0x080056b5
    bl call_r3
    ldr r3, =0x081e2c3f
call_r3:
    bx r3

.balign 4
hold_vblank:
    push {lr}
    bl service_held_vblank
    bl restore_panel_palettes
    pop {r0}
    bx r0

service_held_vblank:
    push {lr}
    bl remap_live_panels
    pop {r3}
    mov lr, r3
    ldr r3, =BATTLE_VBLANK
    bx r3

remap_live_panels:
    push {r4, r5, r6, lr}
    ldr r0, =0x04000006
    ldrh r0, [r0]
    cmp r0, #160
    blo remap_late
    cmp r0, #218
    bhi remap_late
    ldr r4, =OAM
    movs r5, #128
    ldr r6, =FIRST_CACHED_TILE
remap_next:
    movs r0, r4
    bl is_panel
    cmp r0, #0
    beq remap_skip
    ldrh r3, [r4, #4]
    adds r3, r3, r6
    strh r3, [r4, #4]
remap_skip:
    adds r4, #8
    subs r5, #1
    bne remap_next
    movs r0, #1
    b remap_return
remap_late:
    movs r0, #0
remap_return:
    pop {r4, r5, r6}
    pop {r3}
    bx r3

restore_panel_palettes:
    @ The normal palette upload still runs. Keep the palette used by the
    @ old HP panels until the new OAM is published.
    ldr r0, =TEMPORARY_PALETTES
    ldr r1, =PANEL_PALETTES
    movs r2, #16
    ldr r3, =CPU_FAST_SET
    bx r3

.balign 4
finish_vblank:
    movs r0, #1
finish_common:
    push {r4, r5, r6, r7, lr}
    movs r7, r0
    ldr r5, =MAIN_FLAGS
    ldrb r3, [r5]
    movs r6, #1
    ands r6, r3
    movs r0, #1
    orrs r3, r0
    strb r3, [r5]

    ldr r4, =SPRITE_COPY_READY
    ldrb r4, [r4]
.ifdef STAGE_OPENING
    bl service_held_vblank
.else
    cmp r7, #2
    beq finish_intro_service
    bl service_held_vblank
    b finish_serviced
finish_intro_service:
    ldr r3, =BATTLE_VBLANK
    bl call_r3
finish_serviced:
.endif
    ldrb r0, [r5]
    movs r1, #1
    bics r0, r1
    orrs r0, r6
    strb r0, [r5]
    cmp r6, #0
    bne finish_retry
    cmp r4, #0
    beq finish_retry

    @ The regular callback has built OAM and transferred queued graphics.
    @ Commit that OAM during this same VBlank.
    ldr r0, =0x04000006
    ldrh r0, [r0]
    cmp r0, #160
    blo finish_retry
    cmp r0, #223
    bhi finish_retry
    ldr r3, =0x08003ead
    bl call_r3
    b finish_restore

finish_retry:
.ifndef STAGE_OPENING
    cmp r7, #2
    beq intro_retry
.endif
    bl restore_panel_palettes
    cmp r7, #0
    beq finish_restore
    adr r0, finish_vblank_last
    adds r0, #1
    ldr r1, =VBLANK_CALLBACK
    str r0, [r1]
    b finish_return

.ifndef STAGE_OPENING
intro_retry:
    ldr r1, =TEMPORARY_PALETTES
    ldrh r0, [r1]
    subs r0, #1
    strh r0, [r1]
    bl restore_panel_palettes
    ldr r1, =TEMPORARY_PALETTES
    ldrh r0, [r1]
    cmp r0, #0
    bne finish_return
.endif

finish_restore:
    movs r0, #0
    bl set_tile_reservation
    ldr r1, =VBLANK_CALLBACK
    ldr r0, =BATTLE_VBLANK
    str r0, [r1]
finish_return:
    pop {r4, r5, r6, r7}
    pop {r0}
    bx r0

.balign 4
finish_vblank_last:
    movs r0, #0
    b finish_common

.ifndef STAGE_OPENING
.balign 4
intro_finish_vblank:
    movs r0, #2
    b finish_common
.endif

.thumb_func
has_compatible_panels:
    push {r4, r5, r6, lr}
    movs r4, r0
    movs r5, #128
    movs r6, #0
compatible_next:
    ldrh r1, [r4]
    lsls r2, r1, #24
    lsrs r2, r2, #24
    cmp r2, #160
    beq compatible_skip                 @ ResetSpriteData's offscreen placeholder.
    lsls r2, r1, #18
    bmi incompatible                   @ 8bpp sprites use more than 64 tiles.
    ldrh r2, [r4, #4]
    lsls r2, r2, #22
    lsrs r2, r2, #22
    ldr r3, =FIRST_CACHED_TILE - 64
    cmp r2, r3
    bhi incompatible
    movs r0, r4
    bl is_panel
    orrs r6, r0
compatible_skip:
    adds r4, #8
    subs r5, #1
    bne compatible_next
    movs r0, r6
    b compatible_return
incompatible:
    movs r0, #0
compatible_return:
    pop {r4, r5, r6}
    pop {r3}
    bx r3

@ Identify the stock 4bpp HP panel bodies and text overlay objects.
@ Remapped tile indices no longer match, so this commits the remap only once.
.thumb_func
is_panel:
    ldrh r1, [r0, #4]
    lsrs r2, r1, #12
    lsls r1, r1, #22
    lsrs r1, r1, #22
    cmp r2, #4
    beq panel_body
    cmp r2, #5
    bne not_panel

    ldr r2, =0x100
    subs r1, r1, r2
    cmp r1, #33
    bhi not_panel
    ldrh r2, [r0]
    lsrs r2, r2, #8
    ldrh r3, [r0, #2]
    lsrs r3, r3, #14
    cmp r2, #0x40
    bne panel_icon
    cmp r3, #1
    bne not_panel
    cmp r1, #30
    bhi not_panel
    b panel_yes
panel_icon:
    cmp r2, #0
    bne not_panel
    cmp r3, #0
    bne not_panel
    b panel_yes

panel_body:
    cmp r1, #0xe0
    bhi not_panel
    lsls r3, r1, #27
    bne not_panel
    ldrh r3, [r0, #2]
    lsrs r3, r3, #14
    cmp r3, #3
    bne not_panel
    ldrh r2, [r0]
    lsrs r2, r2, #8
    cmp r2, #0x40
    beq panel_yes
    cmp r2, #0
    bne not_panel
    cmp r1, #0xc0
    bhi not_panel
panel_yes:
    movs r0, #1
    bx lr
not_panel:
    movs r0, #0
    bx lr

.thumb_func
set_tile_reservation:
    ldr r3, =BITMAP_TAIL
    movs r2, #RESERVATION_WORDS
reserve_tiles:
    stmia r3!, {r0}
    subs r2, #1
    bne reserve_tiles
    bx lr
.ltorg

@ Opening and fallback rebuilds staged in work RAM.
.ifdef STAGE_OPENING
.equ MAIN_CALLBACK, 0x030014b8
.equ BATTLE_MAIN, 0x08080549
.equ INTRO_STAGE_HANDLE, 0x030018ee
.equ HEAP_ALLOC, 0x080033d9
.equ HEAP_FREE, 0x08003439
.equ OBJ_PALETTES, 0x05000200
.equ OBJ_TILES, 0x06010000
.equ STAGE_PALETTES, 0x10
.equ STAGE_TILES, 0x210
.equ STAGE_LOW_BYTES, 0x2440
.equ STAGE_EXTRA_PAGE, STAGE_TILES + STAGE_LOW_BYTES
.equ STAGE_SIZE, STAGE_EXTRA_PAGE + 0x200
.equ PATCH_ROM, 0x09000000

.balign 4
staged_refresh:
    push {r4, r5, r6, lr}
    ldr r3, =BATTLE_TYPE_FLAGS
    ldr r3, [r3]
    lsls r3, r3, #30
    bmi intro_fallback

    ldr r4, =VBLANK_CALLBACK
    ldr r3, [r4]
    ldr r0, =BATTLE_VBLANK
    cmp r3, r0
    bne intro_fallback

    ldr r5, =MAIN_FLAGS
    ldrb r3, [r5]
    lsls r3, r3, #31
    bmi intro_fallback

    ldr r3, =INTRO_STAGE_HANDLE
    ldrh r0, [r3]
    cmp r0, #0
    bne intro_fallback
    ldr r0, =STAGE_SIZE
    ldr r3, =HEAP_ALLOC
    bl call_r3
    cmp r0, #0
    beq intro_fallback

    movs r6, r0
    @ The health panel renderer needs a temporary 8-tile by 2-tile window.
    movs r0, #2
    lsls r0, r0, #8
    ldr r3, =HEAP_ALLOC
    bl call_r3
    cmp r0, #0
    beq intro_free
    ldr r3, =HEAP_FREE
    bl call_r3

    movs r0, r6
    movs r1, #0
    str r1, [r6]
    str r1, [r6, #8]
    lsls r0, r0, #14
    lsrs r0, r0, #16
    ldr r3, =INTRO_STAGE_HANDLE
    strh r0, [r3]

    ldr r3, =PATCH_ROM + (intro_prepare_vblank - refresh) + 1
    str r3, [r4]
    ldr r3, =VBLANK_INTR_WAIT
    bl call_r3
    ldr r1, [r4]
    ldr r3, =PATCH_ROM + (intro_hold_vblank - refresh) + 1
    cmp r1, r3
    bne intro_free

    ldr r0, =OBJ_TILES
    ldr r1, =STAGE_TILES
    adds r1, r1, r6
    ldr r2, =STAGE_LOW_BYTES / 4
    ldr r3, =CPU_FAST_SET
    bl call_r3
    bl original_refresh

    movs r0, #32
    str r0, [r6, #4]
    ldr r3, =PATCH_ROM + (intro_collect_stage - refresh) + 1
    ldr r0, =MAIN_CALLBACK
    str r3, [r0]
    ldr r3, =PATCH_ROM + (intro_finish_vblank - refresh) + 1
    str r3, [r4]
    b intro_return

intro_free:
    ldr r3, =BATTLE_VBLANK
    str r3, [r4]
    ldr r3, =INTRO_STAGE_HANDLE
    movs r0, #0
    strh r0, [r3]
    movs r0, r6
    ldr r3, =HEAP_FREE
    bl call_r3
intro_fallback:
    bl original_refresh
intro_return:
    pop {r4, r5, r6}
    pop {r0}
    bx r0

@ gMain is word-aligned with two padding bytes after its flags.
@ Store the aligned EWRAM address as a 16-bit word index there.
intro_stage_address:
    ldr r3, =INTRO_STAGE_HANDLE
    ldrh r3, [r3]
    lsls r3, r3, #2
    movs r0, #2
    lsls r0, r0, #24
    adds r0, r0, r3
    bx lr

.balign 4
intro_prepare_vblank:
    push {lr}
    ldr r3, =BATTLE_VBLANK
    bl call_r3
    bl intro_stage_address
    movs r1, r0
    adds r1, #STAGE_PALETTES
    ldr r0, =OBJ_PALETTES
    movs r2, #128
    ldr r3, =CPU_FAST_SET
    bl call_r3

    ldr r3, =MAIN_FLAGS
    ldrb r0, [r3]
    movs r1, #1
    orrs r0, r1
    strb r0, [r3]
    ldr r0, =VBLANK_CALLBACK
    ldr r3, =PATCH_ROM + (intro_hold_vblank - refresh) + 1
    str r3, [r0]
    pop {r0}
    bx r0

.balign 4
intro_hold_vblank:
    push {lr}
    ldr r3, =BATTLE_VBLANK
    bl call_r3
    bl intro_stage_address
    adds r0, #STAGE_PALETTES
    ldr r1, =OBJ_PALETTES
    movs r2, #128
    ldr r3, =CPU_FAST_SET
    bl call_r3
    pop {r0}
    bx r0

.balign 4
intro_finish_vblank:
    push {r4, r5, r6, r7, lr}
    bl intro_stage_address
    movs r4, r0
    ldr r3, =SPRITE_COPY_READY
    ldrb r0, [r3]
    cmp r0, #0
    bne intro_publish
    ldr r0, [r4, #4]
    subs r0, #1
    str r0, [r4, #4]
    bne intro_continue_holding

intro_publish:
    @ Publish every dirty 512-byte tile range inside this VBlank. OAM and
    @ queued sprite copies are then delivered by the regular callback.
    ldr r5, [r4]
    ldr r0, [r4, #8]
    cmp r0, #0
    beq intro_publish_low
    subs r0, #1
    ldr r1, =OBJ_TILES
    adds r1, r1, r0
    ldr r0, =STAGE_EXTRA_PAGE
    adds r0, r0, r4
    ldr r2, =0x040000d4
    str r0, [r2]
    str r1, [r2, #4]
    ldr r0, =0x84000080
    str r0, [r2, #8]
    ldr r0, [r2, #8]
intro_publish_low:
    ldr r6, =STAGE_TILES
    adds r4, r4, r6
    ldr r7, =OBJ_TILES
    ldr r6, =0x040000d4
intro_publish_next:
    lsrs r5, r5, #1
    bcc intro_publish_skip
    str r4, [r6]
    str r7, [r6, #4]
    ldr r0, =0x06012400
    cmp r7, r0
    beq intro_publish_last_page
    ldr r0, =0x84000080
    b intro_publish_dma
intro_publish_last_page:
    ldr r0, =0x84000010
intro_publish_dma:
    str r0, [r6, #8]
    ldr r0, [r6, #8]
intro_publish_skip:
    movs r0, #2
    lsls r0, r0, #8
    adds r4, r4, r0
    adds r7, r7, r0
    cmp r5, #0
    bne intro_publish_next
    ldr r3, =MAIN_FLAGS
    ldrb r0, [r3]
    movs r1, #1
    bics r0, r1
    strb r0, [r3]
    ldr r0, =VBLANK_CALLBACK
    ldr r3, =BATTLE_VBLANK
    str r3, [r0]
    b intro_finish_tail
intro_continue_holding:
    ldr r3, =PATCH_ROM + (intro_hold_vblank - refresh) + 1
intro_finish_tail:
    pop {r4, r5, r6, r7}
    pop {r0}
    mov lr, r0
    bx r3

.balign 4
intro_collect_stage:
    @ Free on the main thread after VBlank has handed off the display.
    ldr r3, =VBLANK_CALLBACK
    ldr r3, [r3]
    ldr r0, =BATTLE_VBLANK
    cmp r3, r0
    bne intro_normal_main
    push {lr}
    bl intro_stage_address
    ldr r3, =INTRO_STAGE_HANDLE
    movs r2, #0
    strh r2, [r3]
    ldr r3, =HEAP_FREE
    bl call_r3
    ldr r3, =MAIN_CALLBACK
    ldr r0, =BATTLE_MAIN
    str r0, [r3]
    pop {r0}
    mov lr, r0
intro_normal_main:
    ldr r3, =BATTLE_MAIN
    bx r3

.ltorg

.balign 4
stage_cpu_set:
    movs r3, #0
    b stage_copy

.balign 4
stage_cpu_fast_set:
    movs r3, #1
stage_copy:
    push {r4, r5, r6, r7}
    push {r0, r1, r2}
    ldr r4, =OBJ_TILES
    subs r4, r1, r4
    lsrs r5, r4, #15
    bne stage_copy_out
    ldr r5, =VBLANK_CALLBACK
    ldr r5, [r5]
    ldr r6, =PATCH_ROM + (intro_hold_vblank - refresh) + 1
    cmp r5, r6
    beq stage_copy_active
    ldr r6, =PATCH_ROM + (intro_finish_vblank - refresh) + 1
    cmp r5, r6
    bne stage_copy_out
stage_copy_active:
    @ r4 is the destination offset. Compute the exclusive end from the
    @ BIOS unit count and retain any fill or word-size flags in r2.
    lsls r5, r2, #11
    lsrs r5, r5, #11
    cmp r5, #0
    beq stage_copy_out
    lsls r5, r5, #1
    cmp r3, #0
    bne stage_word_copy
    lsls r6, r2, #5
    bpl stage_have_count
stage_word_copy:
    lsls r5, r5, #1
stage_have_count:
    adds r5, r5, r4
    ldr r7, =0x8000
    cmp r5, r7
    bhi stage_copy_out
    ldr r6, =INTRO_STAGE_HANDLE
    ldrh r6, [r6]
    lsls r6, r6, #2
    movs r7, #2
    lsls r7, r7, #24
    adds r6, r6, r7
    ldr r7, =STAGE_LOW_BYTES
    cmp r5, r7
    bhi stage_extra_copy
    subs r5, #1
    lsrs r5, r5, #9
    ldr r7, =STAGE_TILES
    adds r1, r6, r7
    adds r1, r1, r4
    lsrs r4, r4, #9
    push {r0}
    ldr r7, [r6]
stage_dirty_next:
    movs r0, #1
    lsls r0, r0, r4
    orrs r7, r0
    adds r4, #1
    cmp r4, r5
    bls stage_dirty_next
    str r7, [r6]
    pop {r0}
    b stage_copy_out

stage_extra_copy:
    @ The auxiliary sprite sheet is allocated separately from the panels.
    @ Keep its page in the final scratch slot when its location varies.
    cmp r4, r7
    blo stage_copy_out
    subs r5, #1
    lsrs r5, r5, #9
    lsrs r7, r4, #9
    cmp r5, r7
    bne stage_copy_out
    lsls r7, r7, #9
    subs r4, r4, r7
    adds r7, #1
    ldr r5, [r6, #8]
    cmp r5, r7
    beq stage_extra_ready
    cmp r5, #0
    bne stage_copy_out
    str r7, [r6, #8]
    push {r0, r1, r2, r3, lr}
    subs r7, #1
    ldr r0, =OBJ_TILES
    adds r0, r0, r7
    ldr r1, =STAGE_EXTRA_PAGE
    adds r1, r1, r6
    movs r2, #128
    ldr r3, =CPU_FAST_SET
    bl call_r3
    pop {r0, r1, r2, r3}
    pop {r7}
    mov lr, r7
stage_extra_ready:
    ldr r7, =STAGE_EXTRA_PAGE
    adds r1, r6, r7
    adds r1, r1, r4
stage_copy_out:
    cmp r3, #0
    bne stage_fast_swi
    swi #0x0b
    b stage_copy_return
stage_fast_swi:
    swi #0x0c
stage_copy_return:
    pop {r0, r1, r2}
    pop {r4, r5, r6, r7}
    pop {r3}
    bx lr
.ltorg

.else
@ Opening rebuild with the original OBJ cache used by v4 and v5.
.balign 4
intro_hold_vblank:
    push {lr}
    ldr r3, =BATTLE_VBLANK
    bl call_r3
    bl restore_panel_palettes
    pop {r0}
    bx r0

@ At send-out the game still owns the trainer and ball graphics allocations.
@ The rebuild discards that allocator state. Snapshot only the HP panel bodies
@ that are visible just before it starts, using the unused end of hardware OBJ.
intro_refresh:
    push {r4, r5, r6, r7, lr}
    ldr r3, =BATTLE_TYPE_FLAGS
    ldr r3, [r3]
    lsls r3, r3, #30
    bmi intro_fallback
    ldr r4, =VBLANK_CALLBACK
    ldr r3, [r4]
    ldr r0, =BATTLE_VBLANK
    cmp r3, r0
    bne intro_fallback
    ldr r5, =MAIN_FLAGS
    ldrb r3, [r5]
    lsls r3, r3, #31
    bmi intro_fallback
    ldr r0, =0x04000000
    ldrh r0, [r0]
    lsls r0, r0, #25
    bpl intro_fallback

    @ Let the existing VBlank finish any queued sprite image transfers first.
    ldr r3, =VBLANK_INTR_WAIT
    bl call_r3
    ldr r0, =0x04000006
    ldrh r0, [r0]
    cmp r0, #160
    blo intro_fallback
    @ Leave at least 22 scanlines to scan OAM and copy the cache.
    cmp r0, #205
    bhi intro_fallback

    bl intro_scan_panels
    cmp r1, #0
    beq intro_fallback
    ldr r6, =INTRO_CACHE_TILE
    subs r6, r6, r0
    lsls r0, r0, #5
    ldr r3, =0x06010000
    adds r0, r0, r3
    lsls r2, r1, #3
    ldr r1, =INTRO_CACHE_VRAM
    ldr r3, =CPU_FAST_SET
    bl call_r3
    ldr r0, =PANEL_PALETTES
    ldr r1, =TEMPORARY_PALETTES
    movs r2, #16
    ldr r3, =CPU_FAST_SET
    bl call_r3
    movs r0, r6
    bl intro_remap_panels

    ldrb r0, [r5]
    movs r1, #1
    orrs r0, r1
    strb r0, [r5]
    ldr r3, =0x09000000 + (intro_hold_vblank - refresh)
    adds r3, #1
    str r3, [r4]
    bl original_refresh
    @ OBJ palette index zero is transparent. Use its cached halfword for
    @ the timeout while the caller finishes its remaining initialization.
    ldr r3, =TEMPORARY_PALETTES
    movs r0, #32
    strh r0, [r3]
    ldr r3, =0x09000000 + (intro_finish_vblank - refresh)
    adds r3, #1
    str r3, [r4]
    ldrb r0, [r5]
    movs r1, #1
    bics r0, r1
    strb r0, [r5]
    b intro_return
intro_fallback:
    bl original_refresh
intro_return:
    pop {r4, r5, r6, r7}
    pop {r0}
    bx r0

@ Return the contiguous 4bpp tile range occupied by panel bodies in hardware.
@ A zero length means no safe cache, including any overlap with a live sprite.
intro_scan_panels:
    push {r4, r5, r6, r7, lr}
    ldr r4, =OAM
    movs r5, #128
    ldr r6, =0x400
    movs r7, #0
intro_scan_next:
    ldrh r1, [r4]
    lsls r2, r1, #24
    lsrs r2, r2, #24
    cmp r2, #160
    beq intro_scan_skip
    lsls r2, r1, #18
    bmi intro_scan_failed
    ldrh r2, [r4, #4]
    lsls r2, r2, #22
    lsrs r2, r2, #22
    ldr r3, =INTRO_CACHE_TILE - 64
    cmp r2, r3
    bhi intro_scan_failed
    movs r0, r4
    bl intro_panel_tiles
    cmp r0, #0
    beq intro_scan_skip
    cmp r2, r6
    bhs intro_found_min
    movs r6, r2
intro_found_min:
    adds r2, r2, r0
    cmp r2, r7
    bls intro_scan_skip
    movs r7, r2
intro_scan_skip:
    adds r4, #8
    subs r5, #1
    bne intro_scan_next
    cmp r7, r6
    bls intro_scan_failed
    subs r1, r7, r6
    movs r3, #128
    lsls r3, r3, #1
    cmp r1, r3
    bhi intro_scan_failed
    movs r0, r6
    b intro_scan_return
intro_scan_failed:
    movs r1, #0
intro_scan_return:
    pop {r4, r5, r6, r7}
    pop {r3}
    bx r3

intro_remap_panels:
    push {r4, r5, r6, lr}
    movs r6, r0
    ldr r4, =OAM
    movs r5, #128
intro_remap_next:
    movs r0, r4
    bl intro_panel_tiles
    cmp r0, #0
    beq intro_remap_skip
    ldrh r3, [r4, #4]
    adds r3, r3, r6
    strh r3, [r4, #4]
intro_remap_skip:
    adds r4, #8
    subs r5, #1
    bne intro_remap_next
    pop {r4, r5, r6}
    pop {r3}
    bx r3

@ Preserve r2, the old tile number used by intro_scan_panels.
intro_panel_tiles:
    ldrb r1, [r0]
    cmp r1, #160
    beq intro_not_panel
    ldrh r1, [r0, #4]
    lsrs r1, r1, #12
    cmp r1, #4
    bne intro_not_panel
    ldrh r3, [r0, #2]
    lsrs r3, r3, #14
    cmp r3, #3
    bne intro_not_panel
    ldrh r1, [r0]
    lsrs r1, r1, #8
    cmp r1, #0x40
    beq intro_wide_panel
    cmp r1, #0
    bne intro_not_panel
    movs r0, #64
    bx lr
intro_wide_panel:
    movs r0, #32
    bx lr
intro_not_panel:
    movs r0, #0
    bx lr
.ltorg
.endif
