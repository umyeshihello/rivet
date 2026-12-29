# cp creates a new file. Guest paths may not escape root or follow symlinks.
.data
readHow: .quad 0x20800,0,0x0c
writeHow: .quad EXCL,0600,0x0c
.text
do_cp:
    next rbx
    next r12
    cmpj ne,"qword ptr [r15]",0,badArgs
    invoke guestSpec,rbx
    jz intoGuest
    sys 437,[source],r13,"offset readHow",24
    call fileSource
    sys 257,[cwd],r12,EXCL,[writeHow+8]
    jmp transferFile
intoGuest:
    invoke guestSpec,r12
    jz badArgs
    sys 257,[cwd],rbx,0x20800
    call fileSource
    sys 437,[source],r13,"offset writeHow",24
transferFile:
    invoke pump,rax,r14
    sys 3
    jmp ok
guestSpec:
    mov r13,rdi
1:  cmpj e,"byte ptr [r13]",0,2f
    inc r13
    cmpj ne,"word ptr [r13-1]",0x2f3a,1b
    mov byte ptr [r13-1],0
    inc r13
    mov rsi,rdi
    invoke openRoot,"offset containers"
    test r13,r13
2:  ret
fileSource:
    mov r14,rax
    sys 5,r14,"offset scratch"
    mov eax,[scratch+24]
    mov edx,eax
    and eax,0xf000
    cmpj ne,eax,0x8000,unsupported
    and edx,0777
    or edx,0600
    mov [writeHow+8],rdx
    ret
