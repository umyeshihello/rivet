vars uid,gid,syncfds,guestRoot
.lcomm capdata,24
.lcomm execPath,4096
.data
.lcomm procRoot,4096
fdPath: .ascii "/proc/self/fd/"
        .zero 24
capHeader: .long 0x20080522,0
how: .quad 0x210000,0,0x0c
.text
# Configure a single-ID rootless user namespace before creating the other
# namespaces. This process stays outside the new PID namespace as its reaper.
isolate:
    raw 102
    mov [uid],rax
    raw 104
    mov [gid],rax
    sys 272,0x10000000
    lit rdi,"/proc/self/setgroups"
    lit rsi,"deny"
    invoke putFile,,,4
.irp id,uid,gid
    lit rdi,"/proc/self/\id\()_map"
    invoke writeMap,,[\id]
.endr
    mov edi,0x2c020000
    cmpj ne,"qword ptr [netHost]",0,1f
    or edi,0x40000000
1:  sys 272
    lit rsi,"/"
    sys 165,0,,0,0x44000,0
    invoke length,[name]
    sys 170,[name],rax
    call prepareMounts
    sys 293,"offset syncfds",0x80000
    sys 57
    jz guest
    mov r12,rax
    mov edi,[pipefds+4]
    raw 3
    invoke putNumber,"offset pidfile",r12
    mov edi,[syncfds+4]
    raw 1,,"offset dot",1
    jmp reapExit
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
guest:
    mov edi,[syncfds+4]
    raw 3
    mov edi,[syncfds]
    raw 0,,"offset scratch",1
    cmpj ne,rax,1,startupFailed
    sys 165,"offset root","offset root",0,4096,0
    sys 2,"offset root",DIR
    mov [guestRoot],rax
    sys 81,rax
.irp dir,proc,dev,tmp
    lit rdi,"\dir"
    call ensureDir
.endr
    lit rsi,"dev"
    lit rdx,"tmpfs"
    lit r8,"mode=755"
    sys 165,rdx,,,6
.irp dev,null,zero,random,urandom
    lit rbx,"/dev/\dev"
    lea r12,[rbx+1]
    sys 2,r12,EXCL,0600
    raw 3,rax
    sys 165,rbx,r12,0,4096,0
.endr
    xor ebx,ebx
1:  cmpj ae,rbx,[mountCount],pivot
    mov r13,[mounts+rbx*8]
    invoke ensureDir,r13
    invoke decimal,[mountFd+rbx*8]
    invoke append,"offset fdPath+14",rax
    sys 165,"offset fdPath",r13,0,4096,0
    cmpj e,"byte ptr [mountRo+rbx]",0,2f
    sys 165,0,r13,0,4135,0
2:  inc rbx
    jmp 1b
pivot:
    lit rsi,"proc"
    lit rdx,"proc"
    sys 165,rdx,,,14,0
    sys 155,"offset dot","offset dot"
    sys 166,"offset dot",2
    lit rdi,"/"
    sys 80
    cmpj e,"qword ptr [readonly]",0,1f
    lit rsi,"/"
    sys 165,0,,0,4135,0
1:  mov edi,[pipefds+4]
    sys 292,,3,0x80000
    sys 436,4,0xffffffff,0
    jmp drop
ensureDir:
    raw 83,,0755
    mov rsi,rdi
    sys 437,[guestRoot],,"offset how",24
    raw 3,rax
    ret
# Pin sources in the new mount namespace. The reaper retains shared locks
# on named volumes while the guest closes all its private descriptors.
.lcomm mountFd,1024
.lcomm mountRo,128
prepareMounts:
    sys 2,"offset store",DIR
    mov [base],rax
    xor ebx,ebx
1:  cmpj ae,rbx,[mountCount],6f
    mov r12,[mounts+rbx*8]
    invoke split,r12,58
    testj z,rdi,badArgs
    cmpj ne,"byte ptr [rdi]",'/',badArgs
    lea r13,[rdi+1]
    invoke split,r13,58
    testj z,rdi,3f
    lit rsi,"ro"
    call equal
    jne badArgs
    inc byte ptr [mountRo+rbx]
3:  invoke valid,r13
    match r13,badArgs,proc,dev
    mov [mounts+rbx*8],r13
    cmpj e,"byte ptr [r12]",'/',4f
    invoke resource,"offset volumes",r12
    sys 73,rax,5
    sys 257,,"offset root",DIR
    jmp 5f
4:  sys 2,r12,DIR
5:  mov [mountFd+rbx*8],rax
    inc rbx
    jmp 1b
6:  ret

# Join a live container through its pidfd. The namespace switch and root
# change occur only in this short-lived CLI process.
join:
    cmpj e,"qword ptr [r15]",0,badArgs
    push r15
    call readConfig
    pop r15
    sys 2,"offset procRoot",0x10000
    mov r12,rax
    mov esi,0x3c020000
    cmpj ne,"qword ptr [netHost]",0,1f
    or esi,0x40000000
1:  sys 308,[pidfd]
    sys 81,r12
    sys 161,"offset dot"
    sys 57
    mov r12,rax
    jnz reapExit
    sys 436,3,0xffffffff,0
    mov qword ptr [attached],2
drop:
    sys 80,[workdir]
    # Lock NOROOT, then clear capabilities. No subsequent exec may gain them.
    sys 157,28,3,0,0,0
    sys 157,38,1,0,0,0
    sys 126,"offset capHeader","offset capdata"
    cmpj e,"qword ptr [attached]",2,execute
    raw 1,3,"offset dot",1
execute:
    mov r12,[r15]
    mov rdi,r12
1:  cmpj e,"byte ptr [rdi]",'/',absolute
    cmpj e,"byte ptr [rdi]",0,searchPath
    inc rdi
    jmp 1b
absolute:
    raw 59,r12,r15,"offset env"
    jmp noExec
searchPath:
.irp dir,/bin/,/usr/bin/,/usr/local/bin/,/sbin/,/usr/sbin/
    lit rsi,"\dir"
    invoke append,"offset execPath"
    invoke append,,r12
    raw 59,"offset execPath",r15,"offset env"
.endr
noExec:
    cmpj e,"qword ptr [attached]",2,1f
    raw 1,3,"offset dot",1
1:
    lit rsi,"rivet: cannot execute command\n",2
    raw 60,127

# Before signaling, compare the process root with this container's stored
# directory. A stale PID alone must never authorize signaling a new process.
.lcomm pidStat,144
.lcomm rootStat,144
verifyRoot:
    lit rsi,"/proc/"
    invoke append,"offset procRoot"
    invoke append,,"offset scratch"
    lit rsi,"/root"
    call append
    sys 4,"offset procRoot","offset pidStat"
    sys 4,"offset root","offset rootStat"
    args "offset pidStat","offset rootStat"
    mov ecx,2
    repe cmpsq
    jne notRunning
    ret
