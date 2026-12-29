# Streaming gzip (RFC 1951/1952), run as a filter process feeding fd 0.
# r12/r13 bound the unread input, rbx/r14 hold the bit buffer and its length,
# rbp is the position in a 64K ring that doubles as the output buffer.
.equ RING,65536
.lcomm input,RING
.lcomm ring,RING
.lcomm crcTable,1024
.lcomm crc,4
# Huffman tables: 16 counts by code length, then symbols in canonical order.
.lcomm literals,32+288*2
.lcomm distances,32+32*2
.lcomm lengths,512
.lcomm offsets,32
vars filter,literalCount,lengthCount
.section .rodata
lengthBase: .word 3,4,5,6,7,8,9,10,11,13,15,17,19,23,27,31,35,43,51,59,67,83,99,115,131,163,195,227,258
lengthExtra: .byte 0,0,0,0,0,0,0,0,1,1,1,1,2,2,2,2,3,3,3,3,4,4,4,4,5,5,5,5,0
distBase: .word 1,2,3,4,5,7,9,13,17,25,33,49,65,97,129,193,257,385,513,769,1025,1537,2049,3073,4097,6145,8193,12289,16385,24577
distExtra: .byte 0,0,0,0,1,1,2,2,3,3,4,4,5,5,6,6,7,7,8,8,9,9,10,10,11,11,12,12,13,13
codeOrder: .byte 16,17,18,0,8,7,9,6,10,5,11,4,12,3,13,2,14,1,15
.text
# Replace stdin with decoded output. Plain input passes through unchanged.
openInput:
    sys pipe2,"offset syncfds",O_CLOEXEC
    sys fork
    jz inflate
    mov [filter],rax
    mov edi,[syncfds]
    sys dup2,,0
    raw close
    mov edi,[syncfds+4]
    raw close
    ret
# Drain padding so the filter verifies the checksum, then check its status.
closeInput:
    invoke pump,-1,0
    invoke reap,[filter]
    testj nz,eax,badArchive
    ret
inflate:
    mov qword ptr [stageActive],0
    mov edi,[syncfds+4]
    sys dup2,,1
    xor r14d,r14d
    xor ebx,ebx
    mov r12d,offset input
1:  mov esi,offset input
    add rsi,r14
    mov edx,RING
    sub rdx,r14
    sys read,0
    add r14,rax
    testj z,rax,2f
    cmpj b,r14,2,1b
2:  lea r13,[r12+r14]
    cmpj e,"word ptr [input]",0x8b1f,3f
    invoke writeAll,1,"offset input",r14
    invoke pump,1,0
    raw exit,0
3:  xor r14d,r14d
    mov ecx,255
4:  mov eax,ecx
    mov edx,8
5:  shr eax,1
    jnc 6f
    xor eax,0xedb88320
6:  dec edx
    jnz 5b
    mov [crcTable+rcx*4],eax
    dec ecx
    jns 4b
member:
    call bits32
    cmp ax,0x8b1f
    jne badGzip
    shr eax,24
    mov r15d,eax                # header flags
    call bits32
    call bits16
    test r15b,4
    jz 2f
    call bits16
    mov r8d,eax
1:  testj z,r8d,2f
    mov ecx,8
    call bits
    dec r8d
    jmp 1b
.irp flag,8,16                  # file name, comment
2:  test r15b,\flag
    jz 2f
1:  mov ecx,8
    call bits
    testj nz,eax,1b
.endr
2:  test r15b,2
    jz 2f
    call bits16
2:  mov dword ptr [crc],-1
    xor ebp,ebp
block:
    mov ecx,1
    call bits
    push rax
    mov ecx,2
    call bits
    testj z,eax,stored
    cmpj e,eax,1,fixed
    cmpj e,eax,2,dynamic
badGzip:  die "corrupt or truncated gzip stream"
stored:
    xor ebx,ebx
    xor r14d,r14d
    call bits16
    mov r15d,eax
    call bits16
    xor eax,0xffff
    cmpj ne,eax,r15d,badGzip
1:  testj z,r15d,endBlock
    mov ecx,8
    call bits
    call emit
    dec r15d
    jmp 1b
.macro fill count,value
    mov al,\value
    mov ecx,\count
    rep stosb
.endm
fixed:
    mov edi,offset lengths
    fill 144,8
    fill 112,9
    fill 24,7
    fill 8,8
    fill 30,5
    mov qword ptr [literalCount],288
    mov qword ptr [lengthCount],318
    jmp buildTables
dynamic:
    mov ecx,5
    call bits
    add eax,257
    cmpj a,eax,286,badGzip
    mov [literalCount],rax
    mov ecx,5
    call bits
    inc eax
    add rax,[literalCount]
    mov [lengthCount],rax
    mov ecx,4
    call bits
    lea r10d,[rax+4]
    mov edi,offset lengths
    fill 19,0
    xor edx,edx
1:  mov ecx,3
    call bits
    movzx ecx,byte ptr [codeOrder+rdx]
    mov [lengths+rcx],al
    inc edx
    cmpj b,edx,r10d,1b
    invoke construct,"offset literals","offset lengths",19
    xor r15d,r15d               # code lengths decoded so far
readLength:
    cmpj ae,r15,[lengthCount],buildTables
    invoke decode,,"offset literals"
    cmpj ae,eax,16,1f
    mov [lengths+r15],al
    inc r15d
    jmp readLength
1:  xor r10d,r10d               # value to repeat
    cmpj a,eax,16,2f
    testj z,r15d,badGzip
    mov r10b,[lengths+r15-1]
    mov ecx,2
    call bits
    add eax,3
    jmp 4f
2:  cmpj a,eax,17,3f
    mov ecx,3
    call bits
    add eax,3
    jmp 4f
3:  mov ecx,7
    call bits
    add eax,11
4:  lea rdi,[lengths+r15]
    mov ecx,eax
    add r15,rax
    cmpj a,r15,[lengthCount],badGzip
    mov eax,r10d
    rep stosb
    jmp readLength
buildTables:
    invoke construct,"offset literals","offset lengths",[literalCount]
    mov rsi,[literalCount]
    mov rdx,[lengthCount]
    sub rdx,rsi
    add rsi,offset lengths
    invoke construct,"offset distances"
codes:
    invoke decode,,"offset literals"
    cmpj ae,eax,256,1f
    call emit
    jmp codes
1:  je endBlock
    sub eax,257
    cmpj ae,eax,29,badGzip
    movzx r15d,word ptr [lengthBase+rax*2]
    movzx ecx,byte ptr [lengthExtra+rax]
    call bits
    add r15d,eax
    invoke decode,,"offset distances"
    cmpj ae,eax,30,badGzip
    movzx r10d,word ptr [distBase+rax*2]
    movzx ecx,byte ptr [distExtra+rax]
    call bits
    add r10d,eax
    mov edx,ebp
    sub edx,r10d
2:  movzx edx,dx                # wrap within the ring
    mov al,[ring+rdx]
    call emit
    inc edx
    dec r15d
    jnz 2b
    jmp codes
endBlock:
    pop rax
    testj z,eax,block
    call flush
    xor ebx,ebx
    xor r14d,r14d
    call bits32
    not eax
    cmpj ne,eax,[crc],badGzip
    call bits32                 # size, already implied by the checksum
    cmpj b,r12,r13,member
    sys read,0,"offset input",RING
    mov r12d,offset input
    lea r13,[r12+rax]
    jnz member
    raw exit,0
emit:
    mov [ring+rbp],al
    inc ebp
    cmpj e,ebp,RING,flush
    ret
flush:
    push rdx
    mov eax,[crc]
    xor ecx,ecx
1:  cmpj ae,ecx,ebp,2f
    movzx edx,al
    xor dl,[ring+rcx]
    shr eax,8
    xor eax,[crcTable+rdx*4]
    inc ecx
    jmp 1b
2:  mov [crc],eax
    invoke writeAll,1,"offset ring",rbp
    xor ebp,ebp
    pop rdx
    ret
# construct(table, code lengths, symbol count)
construct:
    push rdi
    xor eax,eax
    mov ecx,16
    rep stosw
    pop rdi
1:  movzx eax,byte ptr [rsi+rcx]
    inc word ptr [rdi+rax*2]
    inc ecx
    cmpj b,ecx,edx,1b
    xor eax,eax
    mov ecx,1
2:  mov [offsets+rcx*2],ax
    add ax,[rdi+rcx*2]
    inc ecx
    cmpj b,ecx,16,2b
    xor ecx,ecx
3:  movzx eax,byte ptr [rsi+rcx]
    testj z,eax,4f
    movzx r8d,word ptr [offsets+rax*2]
    inc word ptr [offsets+rax*2]
    mov [rdi+r8*2+32],cx
4:  inc ecx
    cmpj b,ecx,edx,3b
    ret
# decode(rsi table) walks the canonical code one bit at a time.
decode:
    xor eax,eax                 # code
    xor edx,edx                 # first code of this length
    xor edi,edi                 # index of its symbol
    mov r8d,1
1:  testj nz,r14d,2f
    call nextByte
2:  dec r14d
    shr rbx,1
    adc eax,0
    movzx ecx,word ptr [rsi+r8*2]
    mov r9d,eax
    sub r9d,edx
    cmpj l,r9d,ecx,3f
    add edi,ecx
    add edx,ecx
    add edx,edx
    add eax,eax
    inc r8d
    cmpj b,r8d,16,1b
    jmp badGzip
3:  add edi,r9d
    movzx eax,word ptr [rsi+rdi*2+32]
    ret
bits32:
    call bits16
    push rax
    call bits16
    shl eax,16
    pop rcx
    or eax,ecx
    ret
bits16:
    mov ecx,16
# bits(ecx count) reads up to 16 bits, least significant first.
bits:
    mov r9d,ecx
1:  cmpj ae,r14d,r9d,2f
    call nextByte
    jmp 1b
2:  mov ecx,r9d
    mov eax,1
    shl eax,cl
    dec eax
    and eax,ebx
    shr rbx,cl
    sub r14d,ecx
    ret
nextByte:
    cmpj b,r12,r13,1f
.irp reg,rax,rdi,rsi,rdx
    push \reg
.endr
    sys read,0,"offset input",RING
    jz badGzip
    mov r12d,offset input
    lea r13,[r12+rax]
.irp reg,rdx,rsi,rdi,rax
    pop \reg
.endr
1:  movzx r11d,byte ptr [r12]
    inc r12
    mov ecx,r14d
    shl r11,cl
    or rbx,r11
    add r14d,8
    ret
