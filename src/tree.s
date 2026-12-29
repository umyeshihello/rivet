# walk consumes its source fd. Visitors receive type/mode in eax/edx,
# descriptors in r12/r13, the basename in r14 and stat pointer in rbp.
# No traversal follows a symlink. Each recursive frame owns its dirent buffer.
vars depth
walk:
    inc qword ptr [depth]
    cmpj a,"qword ptr [depth]",128,badArgs
.irp reg,rbp,rbx,r12,r13,r14,r15
    push \reg
.endr
    mov r12,rdi
    mov r13,rsi
    mov r15,rdx
    sub rsp,8360
    lea rbp,[rsp+8192]
refill:
    sys 217,r12,rsp,8192
    jz walked
    mov [rbp+144],rax
    xor ebx,ebx
visit:
    lea r14,[rsp+rbx+19]
    movzx eax,word ptr [rsp+rbx+16]
    add rbx,rax
    match r14,skip,.,..
    sys 262,r12,r14,rbp,256
    mov eax,[rbp+24]
    mov edx,eax
    and eax,0xf000
    and edx,0777
    call r15
skip:
    cmpj b,rbx,[rbp+144],visit
    jmp refill
walked:
    add rsp,8360
    raw 3,r12
.irp reg,r15,r14,r13,r12,rbx,rbp
    pop \reg
.endr
    dec qword ptr [depth]
    ret

descend:
    sys 257,r12,r14,DIR
    args rax,r13,r15
    jmp walk
copyEntry:
    cmpj e,eax,0x4000,copyDirectory
    cmpj e,eax,0xa000,copyLink
    cmpj ne,eax,0x8000,unsupported
    mov r10d,edx
    or r10d,0600
    sys 257,r12,r14,0x20800
    mov r9,rax
    sys 257,r13,r14,EXCL
    invoke pump,rax,r9
    sys 3
    raw 3,r9
    ret
copyDirectory:
    args rbp,"offset storeStat"
    mov ecx,2
    repe cmpsq
    je badArgs
    or edx,0700
    sys 258,r13,r14
    sys 257,r13,r14,DIR
    push r13
    mov r13,rax
    call descend
    raw 3,r13
    pop r13
    ret
copyLink:
    sys 267,r12,r14,"offset scratch",4095
    mov byte ptr [scratch+rax],0
    sys 266,"offset scratch",r13,r14
    ret
unsupported:  die "unsupported filesystem entry"
deleteEntry:
    cmpj e,eax,0x4000,deleteDir
    sys 263,r12,r14,0
    ret
deleteDir:
    sys 257,r12,r14,DIR
    invoke walk,rax,0,"offset deleteEntry"
    sys 263,r12,r14,512
    ret

# Copy from rsi to rdi. -1 as destination discards archive padding.
# pump reads to EOF, exactCopy requires exactly rdx bytes.
pump:
    mov rdx,-1
exactCopy:
    mov r8,rdi
    mov r9,rsi
    mov r10,rdx
1:  testj z,r10,3f
    mov edx,MAX
    cmp rdx,r10
    cmova rdx,r10
    sys 0,r9,"offset scratch"
    jz 2f
    testj s,r10,4f
    sub r10,rax
4:  cmpj e,r8,-1,1b
    invoke writeAll,r8,,rax
    jmp 1b
2:  testj ns,r10,badArchive
3:  mov rdi,r8
    ret
