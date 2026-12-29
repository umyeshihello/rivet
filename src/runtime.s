vars hostRoot
.lcomm execPath,4096
.lcomm procRoot,4096
.equ MS_BIND,4096
.equ MS_NOSUID,2
.equ MS_NOSUID_NODEV,6
.equ MS_NOEXEC,8
.data
capHeader: .long 0x20080522,0
# Docker's default capability set, confined to the user namespace.
.equ CAPS,0xa80425fb
capdata: .long CAPS,CAPS,0,0,0,0
loopback: .ascii "lo"
        .zero 14
        .quad 1,0,0             # struct ifreq with IFF_UP
readOnly: .quad 1,0,0,0         # struct mount_attr with MOUNT_ATTR_RDONLY
empty: .asciz ""
.text
# Create the remaining namespaces. This process stays outside the new PID
# namespace as its reaper and terminal relay.
isolate:
    cmpj ne,"qword ptr [netHost]",0,1f
    sys unshare,CLONE_NEWNET
    sys socket,2,2,0
    sys ioctl,rax,0x8914,"offset loopback"
    raw close
1:  sys unshare,CLONE_NEWNS|CLONE_NEWUTS|CLONE_NEWIPC|CLONE_NEWPID
    lit rsi,"/"
    sys mount,0,,0,MS_PRIVATE_REC,0
    invoke length,[name]
    mov esi,64
    cmp rax,rsi
    cmova rax,rsi
    sys sethostname,[name],rax
    # The guest moves this private devpts into its own /dev.
    lit rdi,"devpts"
    lit rsi,"/dev/pts"
    lit r8,"newinstance,ptmxmode=0666,mode=0620"
    sys mount,,,rdi,MS_NOSUID|MS_NOEXEC
    call openTerminal
    call prepareMounts
    sys pipe2,"offset syncfds",O_CLOEXEC
    sys fork
    jz guest
    mov r12,rax
    mov edi,[pipefds+4]
    raw close
    call recordRoot
    invoke putNumber,"offset pidfile",r12
    mov edi,[syncfds+4]
    raw write,,"offset dot",1
    jmp relayExit
guest:
    mov edi,[syncfds+4]
    raw close
    mov edi,[syncfds]
    raw read,,"offset scratch",1
    cmpj ne,rax,1,startupFailed
    lit rdi,"/"
    sys open,,DIR|O_CLOEXEC
    mov [hostRoot],rax
    sys mount,"offset root","offset root",0,MS_BIND,0
    sys chdir,"offset root"
    sys pivot_root,"offset dot","offset dot"
    # Absolute paths now resolve inside the container. The host tree stays
    # reachable through hostRoot until it is detached below.
.irp dir,proc,sys,dev
    lit rdi,"/\dir"
    raw mkdir,,0755
.endr
    lit rdi,"proc"
    lit rsi,"/proc"
    sys mount,,,rdi,MS_NOSUID_NODEV|MS_NOEXEC,0
    lit rdi,"sysfs"
    lit rsi,"/sys"
    raw mount,,,rdi,MS_NOSUID_NODEV|MS_NOEXEC|1,0
    lit rdi,"tmpfs"
    lit rsi,"/dev"
    lit r8,"mode=755"
    sys mount,,,rdi,MS_NOSUID_NODEV
.irp dir,/dev/pts,/dev/shm
    lit rdi,"\dir"
    sys mkdir,,0755
.endr
    lit rdi,"tmpfs"
    lit rsi,"/dev/shm"
    lit r8,"mode=1777"
    sys mount,,,rdi,MS_NOSUID_NODEV
.irp dev,null,zero,full,random,urandom,tty
    lit rdi,"/dev/\dev"
    sys open,,EXCL,0600
    raw close,rax
.endr
.irp dev,null,zero,full,random,urandom,tty,pts
    lit rsi,"dev/\dev"
    lit rdx,"/dev/\dev"
    invoke attach,[hostRoot]
.endr
.macro devLink name,target
    lit rdi,"\target"
    lit rsi,"/dev/\name"
    sys symlink
.endm
    devLink ptmx,pts/ptmx
    devLink fd,/proc/self/fd
    devLink stdin,/proc/self/fd/0
    devLink stdout,/proc/self/fd/1
    devLink stderr,/proc/self/fd/2
    lit rdi,"/tmp"
    raw mkdir,,0755
    testj nz,rax,1f
    sys chmod,,01777
1:  invoke makeDirs,[workdir]
    raw mkdir,,0755
    call attachMounts
    sys umount2,"offset dot",MNT_DETACH
    lit rdi,"/"
    sys chdir
    cmpj e,"qword ptr [readonly]",0,1f
    lit rsi,"/"
    sys mount_setattr,AT_FDCWD,,0,"offset readOnly",32
1:  call attachTerminal
    mov edi,[pipefds+4]
    sys dup3,,3,O_CLOEXEC
    sys close_range,4,0xffffffff,0
drop:
    sys chdir,[workdir]
    raw setgroups,0,0           # refused when only one ID is mapped
    # Bound the set first: root regains the whole bounding set at execve.
    xor ebx,ebx
1:  mov eax,CAPS
    bt rax,rbx
    jc 2f
    raw prctl,24,rbx,0,0,0
2:  inc ebx
    cmpj b,ebx,64,1b
    sys prctl,38,1,0,0,0        # PR_SET_NO_NEW_PRIVS
    sys capset,"offset capHeader","offset capdata"
    cmpj e,"qword ptr [joining]",1,execute
    raw write,3,"offset dot",1
execute:
    mov r12,[r15]
    mov rdi,r12
1:  cmpj e,"byte ptr [rdi]",'/',absolute
    cmpj e,"byte ptr [rdi]",0,searchPath
    inc rdi
    jmp 1b
absolute:
    raw execve,r12,r15,"offset env"
    jmp noExec
# Try each directory of the container's own PATH, always the first variable.
searchPath:
    mov rbx,[env]
    add rbx,5
1:  mov r13,rbx
    testj z,rbx,noExec
    invoke split,rbx,58
    mov rbx,rdi
    invoke append,"offset execPath",r13
    lit rsi,"/"
    call append
    invoke append,,r12
    testj z,rbx,2f
    mov byte ptr [rbx-1],58     # the guest receives PATH intact
2:  raw execve,"offset execPath",r15,"offset env"
    jmp 1b
noExec:
    cmpj e,"qword ptr [joining]",1,1f
    raw write,3,"offset dot",1
1:  lit rsi,"rivet: cannot execute command\n",2
    raw exit,127

# makeDirs creates the parents of writable absolute path rdi, preserving it.
makeDirs:
    mov r8,rdi
1:  inc r8
    cmpj e,"byte ptr [r8]",0,2f
    cmpj ne,"byte ptr [r8]",'/',1b
    mov byte ptr [r8],0
    raw mkdir,,0755
    mov byte ptr [r8],'/'
    jmp 1b
2:  ret
# attach(directory fd, path, target) binds a host object. It works across
# pivot_root because the clone is taken by descriptor.
attach:
    mov r9,rdx
    sys open_tree,,,O_CLOEXEC|AT_EMPTY_PATH|1
    sys move_mount,rax,"offset empty",AT_FDCWD,r9,0x14
    raw close
    ret
# Resolve sources before pivoting. The reaper retains shared locks on named
# volumes while the guest closes all its private descriptors.
.lcomm mountFd,1024
.lcomm mountRo,128
prepareMounts:
    sys open,"offset store",DIR
    mov [base],rax
    xor ebx,ebx
1:  cmpj ae,rbx,[mountCount],6f
    mov r12,[mounts+rbx*8]
    invoke split,r12,58
    testj z,rdi,badArgs
    cmpj ne,"byte ptr [rdi]",'/',badArgs
    cmpj e,"byte ptr [rdi+1]",0,badArgs
    mov r13,rdi
    mov [mounts+rbx*8],rdi
    invoke split,,58
    testj z,rdi,3f
    lit rsi,"ro"
    call equal
    jne badArgs
    inc byte ptr [mountRo+rbx]
3:  cmpj e,"byte ptr [r12]",'/',4f
    invoke resource,"offset volumes",r12
    sys flock,rax,LOCK_SH|LOCK_NB
    sys openat,,"offset root",DIR
    jmp 5f
4:  raw open,r12,O_PATH|O_CLOEXEC
    testj ns,rax,5f
    cmpj ae,rbx,HOST_FILES,fail
    xor eax,eax
5:  mov [mountFd+rbx*8],rax
    inc rbx
    jmp 1b
6:  ret
attachMounts:
    xor ebx,ebx
1:  cmpj ae,rbx,[mountCount],5f
    mov r12,[mountFd+rbx*8]
    mov r13,[mounts+rbx*8]
    testj z,r12,4f
    invoke makeDirs,r13
    sys fstat,r12,"offset scratch"
    mov eax,[scratch+ST_MODE]
    and eax,S_IFMT
    cmpj e,eax,S_IFDIR,2f
    raw open,r13,O_CREAT|O_CLOEXEC,0644
    testj ns,rax,3f
    cmpj b,rbx,HOST_FILES,4f
    jmp fail
2:  raw mkdir,r13,0755
3:  invoke attach,r12,"offset empty",r13
    cmpj e,"byte ptr [mountRo+rbx]",0,4f
    sys mount_setattr,AT_FDCWD,r13,0,"offset readOnly",32
4:  inc rbx
    jmp 1b
5:  ret

# Join a live container through its pidfd. The namespace switch and root
# change occur only in this short-lived CLI process.
vars joining
join:
    cmpj e,"qword ptr [r15]",0,badArgs
    push r15
    push qword ptr [tty]
    call readConfig
    pop qword ptr [tty]
    pop r15
    mov qword ptr [detach],0
    call saveTerminal
    sys open,"offset procRoot",O_PATH
    mov r12,rax
    mov esi,CLONE_NEWUSER|CLONE_NEWNS|CLONE_NEWUTS|CLONE_NEWIPC|CLONE_NEWPID
    cmpj ne,"qword ptr [netHost]",0,1f
    or esi,CLONE_NEWNET
1:  sys setns,[pidfd]
    sys fchdir,r12
    sys chroot,"offset dot"
    call openTerminal
    sys fork
    mov r12,rax
    jnz relayExit
    call attachTerminal
    sys close_range,3,0xffffffff,0
    inc qword ptr [joining]
    jmp drop

# Before signaling, compare the process root with this container's stored
# root as recorded at startup. A stale PID alone must never authorize signaling a new process.
.lcomm pidStat,144
.lcomm rootStat,MAX+1
verifyRoot:
    lit rsi,"/proc/"
    invoke append,"offset procRoot"
    invoke append,,"offset scratch"
    lit rsi,"/root"
    call append
    sys stat,"offset procRoot","offset pidStat"
    invoke readSmall,"offset identity","offset rootStat"
    args "offset pidStat","offset rootStat"
    mov ecx,2
    repe cmpsq
    jne notRunning
    ret
