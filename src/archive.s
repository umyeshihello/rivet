# Short-path ustar. Reuse the name field as a stack of path components.
.lcomm header,512
.lcomm zeros,1024
vars tarEnd
do_save:
    invoke openRoot,"offset images",[r15]
    jmp emitArchive
exportRoot:
    sys 2,"offset root",DIR
emitArchive:
    mov qword ptr [tarEnd],offset header
    invoke walk,rax,0,"offset archiveEntry"
    invoke writeAll,1,"offset zeros",1024
    jmp ok

.macro field pos,width
    mov edi,offset header+\pos+\width-1
    mov ecx,\width
    call octal
.endm
octal:
1:  mov dl,al
    and dl,7
    add dl,48
    mov [rdi],dl
    dec rdi
    shr rax,3
    loop 1b
    testj nz,rax,badArchive
    ret
checksum:
    mov rax,0x2020202020202020
    mov [header+148],rax
    xor eax,eax
    mov ecx,512
1:  movzx edx,byte ptr [header+rcx-1]
    add eax,edx
    loop 1b
    ret
archiveEntry:
    push rbx
    push qword ptr [tarEnd]
    mov ebx,eax
    invoke length,r14
    add rax,[tarEnd]
    cmpj ae,rax,"offset header+100",badArchive
    invoke append,[tarEnd],r14
    mov [tarEnd],rdi
    mov ecx,offset header+512
    sub rcx,rdi
    xor eax,eax
    rep stosb
    mov eax,edx
    field 100,7
    mov byte ptr [header+156],'0'
    mov rax,[rbp+48]
    cmpj e,ebx,0x8000,tarHeader
    mov byte ptr [header+156],'5'
    cmpj e,ebx,0x4000,tarEmpty
    cmpj ne,ebx,0xa000,unsupported
    mov byte ptr [header+156],'2'
    sys 267,r12,r14,"offset header+157",101
    cmpj a,rax,100,badArchive
tarEmpty:
    xor eax,eax
tarHeader:
    field 124,11
    mov rax,[rbp+88]
    field 136,11
    lit rsi,"ustar"
    invoke append,"offset header+257"
    mov word ptr [header+263],0x3030
    call checksum
    field 148,6
    mov byte ptr [header+154],0
    invoke writeAll,1,"offset header",512
    cmpj e,ebx,0xa000,tarDone
    cmpj e,ebx,0x4000,tarDirectory
    sys 257,r12,r14,0x20800
    invoke exactCopy,1,rax,[rbp+48]
    raw 3,r9
    mov rdx,[rbp+48]
    neg rdx
    and edx,511
    invoke writeAll,1,"offset zeros"
    jmp tarDone
tarDirectory:
    mov rdi,[tarEnd]
    mov byte ptr [rdi],'/'
    inc qword ptr [tarEnd]
    call descend
tarDone:
    pop qword ptr [tarEnd]
    pop rbx
    ret

badArchive:  die "invalid, truncated or unsupported tar archive"
do_load:
    next rbx
    invoke stage,"offset images",rbx
    sys 2,"offset root",DIR
    mov [guestRoot],rax
loadBlock:
    mov esi,offset header
    mov edx,512
1:  sys 0,0
    jz badArchive
    add rsi,rax
    sub rdx,rax
    jnz 1b
    cmpj e,"byte ptr [header]",0,storeDefault
    invoke parseNumber,"offset header+148",8,8
    mov rbx,rax
    call checksum
    cmpj ne,eax,ebx,badArchive
    cmpj ne,"byte ptr [header+345]",0,badArchive
    invoke parseNumber,"offset header+100",8,8
    and eax,0777
    or eax,0600
    mov r13,rax
    invoke parseNumber,"offset header+124",8,12
    mov r14,rax
    # Split the last component and pin its parent beneath the staging root.
    mov byte ptr [header+100],0
    invoke length,"offset header"
    lea rbx,[header+rax-1]
    cmpj ne,"byte ptr [rbx]",'/',2f
    mov byte ptr [rbx],0
2:  mov esi,offset dot
3:  cmpj e,rbx,"offset header",4f
    dec rbx
    cmpj ne,"byte ptr [rbx]",'/',3b
    mov byte ptr [rbx],0
    inc rbx
    mov esi,offset header
4:  sys 437,[guestRoot],,"offset how",24
    mov r12,rax
    match rbx,badArchive,..
    match rbx,loadDot,.
    mov al,[header+156]
    cmpj e,al,'5',loadDir
    cmpj e,al,'2',loadLink
    testj z,al,loadFile
    cmpj ne,al,'0',badArchive
loadFile:
    sys 257,r12,rbx,EXCL,r13
    invoke exactCopy,rax,0,r14
    sys 3
    neg r14
    and r14d,511
    invoke exactCopy,-1,0,r14
    jmp loadNext
loadDir:
    or r13d,0700
    sys 258,r12,rbx,r13
    jmp loadZero
loadLink:
    mov byte ptr [header+257],0
    sys 266,"offset header+157",r12,rbx
    jmp loadZero
loadDot:
    cmpj ne,"byte ptr [header+156]",'5',badArchive
loadZero:
    testj nz,r14,badArchive
loadNext:
    raw 3,r12
    jmp loadBlock
