# walk consumes its source fd. Visitors receive the file type in eax,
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
    sys getdents64,r12,rsp,8192
    jz walked
    mov [rbp+144],rax
    xor ebx,ebx
visit:
    lea r14,[rsp+rbx+19]
    movzx eax,word ptr [rsp+rbx+16]
    add rbx,rax
    match r14,skip,.,..
    sys newfstatat,r12,r14,rbp,AT_NOFOLLOW
    mov eax,[rbp+ST_MODE]
    and eax,S_IFMT
    call r15
skip:
    cmpj b,rbx,[rbp+144],visit
    jmp refill
walked:
    add rsp,8360
    raw close,r12
.irp reg,r15,r14,r13,r12,rbx,rbp
    pop \reg
.endr
    dec qword ptr [depth]
    ret

descend:
    sys openat,r12,r14,DIR
    args rax,r13,r15
    jmp walk
copyEntry:
    cmpj e,eax,S_IFDIR,copyDirectory
    cmpj e,eax,S_IFLNK,copyLink
    cmpj ne,eax,S_IFREG,copySpecial
    sys openat,r12,r14,O_NOFOLLOW|O_NONBLOCK
    mov r9,rax
    sys openat,r13,r14,EXCL,0600
    invoke pump,rax,r9
    sys close
    raw close,r9
stampCopy:
    args r13,r14,rbp
# stamp(directory fd, name, stat) restores owner, mode and times. An owner
# outside the user namespace stays root, as do all files of a foreign tree.
stamp:
    mov r9,rdx
    cmpj ne,"qword ptr [foreign]",0,1f
    mov edx,[r9+ST_UID]
    mov r10d,[r9+ST_GID]
    raw fchownat,,,,,AT_NOFOLLOW
1:  mov edx,[r9+ST_MODE]
    mov eax,edx
    and eax,S_IFMT
    and edx,07777
    cmpj e,eax,S_IFLNK,2f
    sys fchmodat
2:  lea rdx,[r9+ST_ATIME]
    sys utimensat,,,,AT_NOFOLLOW
    ret
copyDirectory:
    args rbp,"offset storeStat"
    mov ecx,2
    repe cmpsq
    je badArgs
    sys mkdirat,r13,r14,0700
    sys openat,r13,r14,DIR
    push r13
    mov r13,rax
    call descend
    raw close,r13
    pop r13
    jmp stampCopy
copyLink:
    sys readlinkat,r12,r14,"offset scratch",4095
    mov byte ptr [scratch+rax],0
    sys symlinkat,"offset scratch",r13,r14
    jmp stampCopy
# FIFOs and sockets copy. Device nodes cannot be created without privilege.
copySpecial:
    mov edx,[rbp+ST_MODE]
    raw mknodat,r13,r14,,0
    testj ns,rax,stampCopy
    ret
unsupported:  die "unsupported filesystem entry"
deleteEntry:
    cmpj e,eax,S_IFDIR,deleteDir
    sys unlinkat,r12,r14,0
    ret
deleteDir:
    sys openat,r12,r14,DIR
    invoke walk,rax,0,"offset deleteEntry"
    sys unlinkat,r12,r14,AT_REMOVEDIR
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
    sys read,r9,"offset scratch"
    jz 2f
    testj s,r10,4f
    sub r10,rax
4:  cmpj e,r8,-1,1b
    invoke writeAll,r8,,rax
    jmp 1b
2:  testj ns,r10,badArchive
3:  mov rdi,r8
    ret
