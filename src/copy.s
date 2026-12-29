# cp creates a new file. Guest paths and symlinks resolve inside the root.
.data
readHow: .quad O_NONBLOCK,0,RESOLVE_IN_ROOT
writeHow: .quad EXCL,0600,RESOLVE_IN_ROOT
.text
do_cp:
    next rbx
    next r12
    cmpj ne,"qword ptr [r15]",0,badArgs
    invoke guestSpec,rbx
    jz intoGuest
    sys openat2,[source],r13,"offset readHow",24
    call fileSource
    sys openat,[cwd],r12,EXCL,[writeHow+8]
    jmp transferFile
intoGuest:
    invoke guestSpec,r12
    jz badArgs
    sys openat,[cwd],rbx,O_NONBLOCK
    call fileSource
    sys openat2,[source],r13,"offset writeHow",24
transferFile:
    invoke pump,rax,r14
    sys close
    jmp ok
guestSpec:
    mov r13,rdi
1:  cmpj e,"byte ptr [r13]",0,2f
    inc r13
    cmpj ne,"word ptr [r13-1]",0x2f3a,1b
    mov byte ptr [r13-1],0
    inc r13
    mov rsi,rdi
    invoke selectEntity,"offset containers"
    sys fchdir,rax
    # The shared lock keeps a stopped container from starting meanwhile.
    raw flock,[entity],LOCK_SH|LOCK_NB
    testj s,rax,3f
    invoke requireRoot,"offset readWrite"
    sys open,"offset root",DIR
    jmp 4f
3:  call findProcess
    sys open,"offset procRoot",O_PATH|0x10000
4:  mov [source],rax
    call enterUser
    test r13,r13
2:  ret
fileSource:
    mov r14,rax
    sys fstat,r14,"offset scratch"
    mov eax,[scratch+ST_MODE]
    mov edx,eax
    and eax,S_IFMT
    cmpj ne,eax,S_IFREG,unsupported
    and edx,0777
    or edx,0600
    mov [writeHow+8],rdx
    ret
