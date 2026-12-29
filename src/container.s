.lcomm config,MAX+8
.lcomm vectors,MAX+16
.lcomm mounts,1024
.lcomm generated,24
vars detach,autoRemove,netHost,readonly,workdir
vars mountCount,pidfd,pipefds,waitStatus,attached
.data
envCount: .quad 2
.lcomm env,4096
guestPath: .asciz "PATH=/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
guestHome: .asciz "HOME=/"
.text
# Read a saved NUL-delimited argument list into r15. Reject partial records.
readArgs:
    call readSmall
    testj z,rax,badArgs
    mov rcx,rax
    mov rdi,rsi
    mov r15d,offset vectors
    mov rdx,r15
1:  jrcxz 2f
    cmpj ae,rdx,"offset vectors+MAX",badArgs
    mov [rdx],rdi
    add rdx,8
    xor eax,eax
    repne scasb
    jne badArgs
    jmp 1b
2:  mov qword ptr [rdx],0
    ret
newContainer:
    push r15
    call parseConfig
    mov r12,[name]
    testj nz,r12,named
    raw 39
    invoke decimal,rax
    mov r12d,offset generated
    invoke append,r12,rax
named:
    invoke cloneRoot,"offset images",rbx,"offset containers"
    pop rsi
    invoke storeArgs,"offset cfg"
    cmpj e,"qword ptr [r15]",0,1f
    invoke storeArgs,"offset cmd",r15
    jmp 3f
1:  mov esi,offset defaults
    testj g,rbx,2f
    lit rsi,"/bin/sh"
    mov ebx,8
2:  invoke putFile,"offset cmd",,rbx
3:  call publish
    match r14,printName,create
    jmp startHere
readConfig:
    invoke readArgs,"offset cfg","offset config"
parseConfig:
    mov qword ptr [env],offset guestPath
    mov qword ptr [env+8],offset guestHome
    lit rax,"/"
    mov [workdir],rax
parseNext:
    next rbx
    cmpj ne,"byte ptr [rbx]",'-',parsed
    switch rbx,autoRemove,parseNext,--rm
    switch rbx,readonly,parseNext,--read-only
    switch rbx,detach,parseNext,--detach,-d
    next r12
    match rbx,flagName,--name
    match rbx,flagEnv,-e,--env
    match rbx,flagNet,--network
    match rbx,flagVolume,-v,--volume
    match rbx,flagWork,-w,--workdir
    jmp badArgs
flagName:
    invoke valid,r12
    cmpj ne,"qword ptr [name]",0,parseNext
    mov [name],r12
    jmp parseNext
flagWork:
    mov [workdir],r12
    jmp parseNext
flagNet:
    match r12,parseNext,none
    switch r12,netHost,parseNext,host
    jmp badArgs
.macro collect label,array,count,limit
\label:
    mov rax,[\count]
    cmpj ae,rax,\limit,badArgs
    mov [\array+rax*8],r12
    inc qword ptr [\count]
    jmp parseNext
.endm
collect flagEnv,env,envCount,510
collect flagVolume,mounts,mountCount,128
parsed:
    invoke valid,rbx
    ret
existing:
    next rbx
    switch rbx,force,existing,-f
    switch rbx,attached,existing,-a
    invoke selectEntity,"offset containers",rbx
    sys 81,rax
    match r14,logs,logs
    match r14,exportRoot,export
    match r14,inspect,inspect
    match r14,waitContainer,wait
    match r14,rename,rename
    raw 73,[entity],6
    testj s,rax,running
    match r14,removeEntity,rm
    match r14,startExisting,restart,start
    jmp notRunning
rename:
    invoke exclusive,[entity]
    invoke valid,[r15]
    sys 316,[parent],[name],[parent],[r15],1
    jmp ok
.section .rodata
delay: .quad 0,100000000
.text
logs:
    sys 2,"offset logfile",0x20000
    mov r12,rax
drain:
    invoke pump,1,r12
    cmpj e,"qword ptr [force]",0,ok
    raw 73,[entity],5
    testj ns,rax,finalDrain
    cmpj ne,rax,-11,fail
    raw 35,"offset delay",0
    jmp drain
finalDrain:
    mov qword ptr [force],0
    jmp drain
inspect:
    say "name: "
    invoke line,[name]
    say "config: "
    invoke readSmall,"offset cfg","offset config"
    mov rcx,rax
    mov edi,offset config
    xor eax,eax
1:  jrcxz 2f
    repne scasb
    jne 2f
    mov byte ptr [rdi-1],32
    jmp 1b
2:  invoke line,"offset config"
    raw 73,[entity],6
    testj s,rax,4f
    say "state: stopped\n"
    jmp ok
4:  say "state: running\n"
    jmp ok
waitContainer:
    sys 73,[entity],2
    invoke readSmall,"offset statusfile","offset scratch"
    invoke line,"offset scratch"
    jmp ok
running:
    match r14,busy,start
    invoke readSmall,"offset pidfile","offset scratch"
    invoke parseNumber,"offset scratch",10,10
    sys 434,rax,0
    mov [pidfd],rax
    call verifyRoot
    # Check the lock again after obtaining the stable kernel process handle.
    raw 73,[entity],6
    testj ns,rax,notRunning
    match r14,join,exec
    mov ebx,19
    match r14,sendSignal,pause
    mov ebx,18
    match r14,sendSignal,unpause
    match r14,forceRemove,rm
    match r14,killNow,kill
    raw 424,[pidfd],15,0,0
    push qword ptr [pidfd]
    mov word ptr [rsp+4],1
    sys 7,rsp,1,5000
    pop rdi
    jnz stopped
    jmp killNow
forceRemove:
    cmpj e,"qword ptr [force]",0,busy
killNow:
    mov ebx,9
sendSignal:
    sys 424,[pidfd],rbx,0,0
    cmpj ne,ebx,9,printName
stopped:
    sys 73,[entity],2
    match r14,removeEntity,rm
    match r14,startExisting,restart
printName:
    invoke line,[name]
    jmp ok
startExisting:
    call readConfig
    cmp qword ptr [attached],0
    sete byte ptr [detach]
startHere:
    invoke exclusive,[entity]
    invoke readArgs,"offset cmd","offset defaults"
    raw 87,"offset pidfile"
    raw 87,"offset statusfile"
    sys 293,"offset pipefds",0x80000
    sys 57
    jz supervisor
    mov r12,rax
    mov edi,[pipefds+4]
    raw 3
    # Only the monitor owns the lock after startup.
    raw 3,[entity]
    mov edi,[pipefds]
    raw 0,,"offset scratch",1
    cmpj ne,rax,1,startupFailed
    # A second byte means execve failed. CLOEXEC signals success with EOF.
    raw 0,,"offset scratch",1
    testj nz,rax,reapExit
    cmpj ne,"qword ptr [detach]",0,printName
reapExit:
    invoke reap,r12
    raw 60,rax
startupFailed:
    invoke reap,r12
    die "container startup failed"
supervisor:
    mov edi,[pipefds]
    raw 3
    cmpj e,"qword ptr [detach]",0,1f
    raw 112
    lit rdi,"/dev/null"
    sys 2,,0
    raw 33,rax,0
    sys 2,"offset logfile",0x20441,0600
    raw 33,rax,1
    raw 33,1,2
1:  sys 57
    jz isolate
    mov r12,rax
    mov edi,[pipefds+4]
    raw 3
    invoke reap,r12
    mov rbx,rax
    raw 87,"offset pidfile"
    invoke putNumber,"offset statusfile",rbx
    cmpj e,"qword ptr [autoRemove]",0,2f
    call deleteNamed
2:  raw 60,rbx
reap:
    raw 61,,"offset waitStatus",0,0
    cmpj e,rax,-4,reap
    testj s,rax,fail
    mov eax,[waitStatus]
    test al,127
    jz 1f
    and eax,127
    add eax,128
    ret
1:  shr eax,8
    ret
