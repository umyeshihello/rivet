# Enter one user namespace for all work on container files, so ownership
# survives storage. newuidmap/newgidmap (setuid helpers, the only way to obtain
# more than one ID) map the subordinate range. Without them only root exists.
.equ CLONE_NEWNS,0x20000
.equ CLONE_NEWUTS,0x04000000
.equ CLONE_NEWIPC,0x08000000
.equ CLONE_NEWUSER,0x10000000
.equ CLONE_NEWPID,0x20000000
.equ CLONE_NEWNET,0x40000000
vars uid,gid,syncfds,mapped
.lcomm hostPid,24
.lcomm hostId,24
.data
one: .asciz "1"
zero: .asciz "0"
# newuidmap PID 0 HOST-ID 1 1 SUB-START SUB-COUNT
mapArgs: .quad 0,hostPid,zero,hostId,one,one,0,0,0
.text
enterUser:
    cmpj ne,"qword ptr [mapped]",0,1f
.irp reg,rdi,rsi,rbx,r12
    push \reg
.endr
    raw getuid
    mov [uid],rax
    raw getgid
    mov [gid],rax
    raw getpid
    invoke decimal,rax
    invoke append,"offset hostPid",rax
    sys pipe2,"offset syncfds",O_CLOEXEC
    sys fork
    jz mapHelper
    mov r12,rax
    sys unshare,CLONE_NEWUSER
    mov edi,[syncfds+4]
    raw write,,"offset dot",1
    raw close
    mov edi,[syncfds]
    raw close
    invoke reap,r12
    testj z,eax,2f
    cmpj ne,eax,1,mapFailed
    lit rdi,"/proc/self/setgroups"
    lit rsi,"deny"
    invoke putFile,,,4
.irp id,uid,gid
    lit rdi,"/proc/self/\id\()_map"
    invoke writeMap,,[\id]
.endr
2:  inc qword ptr [mapped]
.irp reg,r12,rbx,rsi,rdi
    pop \reg
.endr
1:  ret
mapFailed:  die "newgidmap failed, check /etc/subgid"
# decimal leaves room on both ends for the mapping "0 <host-id> 1".
writeMap:
    push rdi
    invoke decimal,rsi
    mov word ptr [rsi-2],0x2030
    mov word ptr [rsi+rdx],0x3120
    sub rsi,2
    add rdx,4
    pop rdi
    jmp putFile
# Exit 0 when both ranges are mapped, 1 when none is available.
mapHelper:
    mov edi,[syncfds]
    raw read,,"offset scratch",1
    cmpj ne,rax,1,2f
    call loginName
.irp id,uid,gid
    lit rdi,"/etc/sub\id"
    lit rsi,"/usr/bin/new\id\()map"
    invoke mapRange,,,[\id]
    testj nz,eax,1f
.endr
    raw exit,0
1:  lit rsi,"/usr/bin/newuidmap"
    invoke equal,[mapArgs]
    je 2f
    raw exit,2
2:  raw exit,1
# loginName finds the user's passwd entry and leaves its name in r12.
loginName:
    lit rdi,"/etc/passwd"
    invoke optionalFile,,"offset recipe"
    mov ebx,offset recipe
1:  mov r12,rbx
    testj z,rbx,2f
    invoke split,rbx,10
    mov rbx,rdi
    invoke split,r12,58
    invoke split,,58
    mov r13,rdi
    invoke split,,58
    testj z,r13,1b
    invoke decimal,[uid]
    invoke equal,r13,rax
    jne 1b
2:  ret
# mapRange(subordinate file, program, own ID) returns zero on success.
mapRange:
    mov [mapArgs],rsi
    push rdx
    invoke optionalFile,,"offset recipe"
    pop rdi
    testj s,rax,2f
    testj z,r12,2f
    invoke decimal,rdi
    invoke append,"offset hostId",rax
    mov ebx,offset recipe
1:  testj z,rbx,2f
    mov r13,rbx
    invoke split,rbx,10
    mov rbx,rdi
    invoke split,r13,58
    mov r14,rdi
    invoke equal,r13,r12
    jne 1b
    invoke split,r14,58
    testj z,rdi,1b
    mov [mapArgs+48],r14
    mov [mapArgs+56],rdi
    sys fork
    jz 3f
    invoke reap,rax
    ret
2:  mov eax,1
    ret
3:  raw execve,[mapArgs],"offset mapArgs",0
    raw exit,127
