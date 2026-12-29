.equ HOST_FILES,2               # resolv.conf and hosts lead the mount list
.lcomm config,MAX+8
.lcomm vectors,MAX+16
.lcomm mounts,1024
.lcomm generated,24
vars detach,autoRemove,netHost,readonly,workdir
vars mountCount,pidfd,pipefds,waitStatus,attached
.lcomm env,4096
.data
guestPath: .asciz "PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin"
guestHome: .asciz "HOME=/root"
guestTerm: .asciz "TERM=xterm"
hostResolv: .asciz "/etc/resolv.conf:/etc/resolv.conf"
hostNames: .asciz "/etc/hosts:/etc/hosts"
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
    match r14,1f,create
    call saveTerminal           # fail before anything is created
1:  mov r12,[name]
    testj nz,r12,named
    raw getpid
    invoke decimal,rax
    mov r12d,offset generated
    invoke append,r12,rax
named:
    invoke newLayer,rbx,r12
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
    mov qword ptr [env+16],offset guestTerm
    mov qword ptr [mounts],offset hostResolv
    mov qword ptr [mounts+8],offset hostNames
    mov qword ptr [mountCount],HOST_FILES
    lit rax,"/"
    mov [workdir],rax
parseNext:
    next rbx
    cmpj ne,"byte ptr [rbx]",'-',parsed
    switch rbx,autoRemove,parseNext,--rm
    switch rbx,readonly,parseNext,--read-only
    switch rbx,detach,parseNext,--detach,-d
    switch rbx,tty,parseNext,-t,--tty,-it,-ti
    match rbx,parseNext,-i,--interactive
    match rbx,flagDetachedTty,-dit,-dti,-itd,-tid,-td,-dt
    next r12
    match rbx,flagName,--name
    match rbx,flagEnv,-e,--env
    match rbx,flagNet,--network
    match rbx,flagVolume,-v,--volume
    match rbx,flagWork,-w,--workdir
    jmp badArgs
flagDetachedTty:
    inc qword ptr [detach]
    inc qword ptr [tty]
    jmp parseNext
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
flagVolume:
    mov rax,[mountCount]
    cmpj ae,rax,128,badArgs
    mov [mounts+rax*8],r12
    inc qword ptr [mountCount]
    jmp parseNext
# Replace an existing variable of the same name, defaults included.
flagEnv:
    mov edi,offset env
1:  cmpj ae,rdi,"offset env+4088",badArgs
    mov rdx,[rdi]
    testj z,rdx,3f
    mov rsi,r12
2:  mov al,[rsi]
    cmpj ne,al,[rdx],4f
    inc rsi
    inc rdx
    cmpj ne,al,'=',2b
3:  mov [rdi],r12
    jmp parseNext
4:  add rdi,8
    jmp 1b
parsed:
    invoke valid,rbx
    ret
existing:
    next rbx
    switch rbx,force,existing,-f
    switch rbx,attached,existing,-a
    switch rbx,tty,existing,-t,--tty,-it,-ti
    match rbx,existing,-i,--interactive
    invoke selectEntity,"offset containers",rbx
    sys fchdir,rax
    match r14,logs,logs
    match r14,exportRoot,export
    match r14,inspect,inspect
    match r14,waitContainer,wait
    match r14,rename,rename
    raw flock,[entity],LOCK_EX|LOCK_NB
    testj s,rax,running
    match r14,removeEntity,rm
    match r14,startExisting,restart,start
    jmp notRunning
rename:
    invoke exclusive,[entity]
    invoke valid,[r15]
    sys renameat2,[parent],[name],[parent],[r15],1
    jmp ok
.section .rodata
delay: .quad 0,100000000
.text
logs:
    sys open,"offset logfile",O_NOFOLLOW
    mov r12,rax
drain:
    invoke pump,1,r12
    cmpj e,"qword ptr [force]",0,ok
    raw flock,[entity],LOCK_SH|LOCK_NB
    testj ns,rax,finalDrain
    cmpj ne,rax,-11,fail
    raw nanosleep,"offset delay",0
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
    raw flock,[entity],LOCK_EX|LOCK_NB
    testj s,rax,4f
    say "state: stopped\n"
    jmp ok
4:  say "state: running\n"
    jmp ok
waitContainer:
    sys flock,[entity],LOCK_EX
    invoke readSmall,"offset statusfile","offset scratch"
    invoke line,"offset scratch"
    jmp ok
running:
    match r14,busy,start
    call findProcess
    match r14,join,exec
    mov ebx,19
    match r14,sendSignal,pause
    mov ebx,18
    match r14,sendSignal,unpause
    match r14,forceRemove,rm
    match r14,killNow,kill
    raw pidfd_send_signal,[pidfd],15,0,0
    push qword ptr [pidfd]
    mov word ptr [rsp+4],1
    sys poll,rsp,1,5000
    pop rdi
    jnz stopped
    jmp killNow
# Open a stable handle to the workload and prove that it is this container.
findProcess:
    invoke readSmall,"offset pidfile","offset scratch"
    invoke parseNumber,"offset scratch",10,10
    sys pidfd_open,rax,0
    mov [pidfd],rax
    call verifyRoot
    # Check the lock again now that the process cannot be replaced.
    raw flock,[entity],LOCK_EX|LOCK_NB
    testj ns,rax,notRunning
    ret
forceRemove:
    cmpj e,"qword ptr [force]",0,busy
killNow:
    mov ebx,9
sendSignal:
    sys pidfd_send_signal,[pidfd],rbx,0,0
    cmpj ne,ebx,9,printName
stopped:
    sys flock,[entity],LOCK_EX
    match r14,removeEntity,rm
    match r14,startExisting,restart
printName:
    invoke line,[name]
    jmp ok
startExisting:
    call readConfig
    cmp qword ptr [attached],0
    sete byte ptr [detach]
    call saveTerminal
    invoke exclusive,[entity]
    invoke requireRoot,"offset readWrite"
startHere:
    invoke exclusive,[entity]
    invoke readArgs,"offset cmd","offset defaults"
    raw unlink,"offset pidfile"
    raw unlink,"offset statusfile"
    sys pipe2,"offset pipefds",O_CLOEXEC
    sys fork
    jz supervisor
    mov r12,rax
    mov edi,[pipefds+4]
    raw close
    # Only the monitor owns the lock after startup.
    raw close,[entity]
    mov edi,[pipefds]
    raw read,,"offset scratch",1
    cmpj ne,rax,1,startupFailed
    # A second byte means execve failed. CLOEXEC signals success with EOF.
    raw read,,"offset scratch",1
    testj nz,rax,reapExit
    cmpj ne,"qword ptr [detach]",0,printName
    jmp reapExit
relayExit:
    call relay
reapExit:
    call ignoreKeys
    invoke reap,r12
    raw exit,rax
startupFailed:
    invoke reap,r12
    die "container startup failed"
supervisor:
    mov edi,[pipefds]
    raw close
    cmpj e,"qword ptr [detach]",0,1f
    raw setsid
    lit rdi,"/dev/null"
    sys open,,0
    raw dup2,rax,0
    sys open,"offset logfile",0x20441,0600
    raw dup2,rax,1
    raw dup2,1,2
1:  sys fork
    jz isolate
    mov r12,rax
    call ignoreKeys
    mov edi,[pipefds+4]
    raw close
    invoke reap,r12
    mov rbx,rax
    raw unlink,"offset pidfile"
    invoke putNumber,"offset statusfile",rbx
    cmpj e,"qword ptr [autoRemove]",0,2f
    call deleteNamed
2:  raw exit,rbx
reap:
    raw wait4,,"offset waitStatus",0,0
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
