# Pseudo-terminal support for run/start/exec -t. The slave belongs to the
# container's own devpts; a process outside its PID namespace relays bytes.
.equ TCGETS,0x5401
.equ TCSETSW,0x5403
.equ TIOCGWINSZ,0x5413
.equ TIOCSWINSZ,0x5414
.equ TIOCSPTLCK,0x40045431
.equ TIOCGPTN,0x80045430
vars tty,master,winsize,unlocked
.lcomm termSaved,64
.lcomm termRaw,64
.data
ttyPath: .ascii "/dev/pts/"
        .zero 24
resizeMask: .quad 1<<27         # SIGWINCH
ignore: .quad 1,0,0,0           # struct sigaction with SIG_IGN
pollfds: .long 0,1,0,1,0,1      # stdin, master, signalfd, all POLLIN
.text
# Record the caller's terminal before anything changes it.
saveTerminal:
    cmpj e,"qword ptr [tty]",0,1f
    cmpj ne,"qword ptr [detach]",0,1f
    raw ioctl,0,TCGETS,"offset termSaved"
    testj s,rax,noTerminal
1:  ret
noTerminal:  die "-t needs a terminal on stdin (omit it, or add -d)"
# In the container's mount namespace, allocate a master and name its slave.
openTerminal:
    cmpj e,"qword ptr [tty]",0,1f
    lit rdi,"/dev/pts/ptmx"
    sys open,,0x80102           # O_RDWR|O_NOCTTY|O_CLOEXEC
    mov [master],rax
    sys ioctl,rax,TIOCSPTLCK,"offset unlocked"
    sys ioctl,,TIOCGPTN,"offset scratch"
    mov eax,[scratch]
    invoke decimal,rax
    invoke append,"offset ttyPath+9",rax
1:  ret
# Make the slave the controlling terminal and standard streams.
attachTerminal:
    cmpj e,"qword ptr [tty]",0,1f
    raw setsid
    sys open,"offset ttyPath",2
    sys dup2,rax,0
    sys dup2,,1
    sys dup2,,2
    raw close
1:  ret
# Copy bytes until the last slave closes. Detached terminals have no input.
relay:
    cmpj e,"qword ptr [tty]",0,done
    sys rt_sigprocmask,0,"offset resizeMask",0,8
    sys signalfd4,-1,"offset resizeMask",8,O_CLOEXEC
    mov [pollfds+16],eax
    mov eax,[master]
    mov [pollfds+8],eax
    mov dword ptr [pollfds],-1
    cmpj ne,"qword ptr [detach]",0,resize
    mov dword ptr [pollfds],0
    args "offset termRaw","offset termSaved"
    mov ecx,8
    rep movsq
    # The changes cfmakeraw(3) makes to c_iflag, c_oflag, c_lflag and c_cc.
    and dword ptr [termRaw],~0x5eb
    and dword ptr [termRaw+4],~1
    and dword ptr [termRaw+12],~0x804b
    mov word ptr [termRaw+22],0x100
    raw ioctl,0,TCSETSW,"offset termRaw"
resize:
    raw ioctl,0,TIOCGWINSZ,"offset winsize"
    raw ioctl,[master],TIOCSWINSZ,"offset winsize"
pollLoop:
    raw poll,"offset pollfds",3,-1
    testj s,rax,pollLoop
    cmpj e,"word ptr [pollfds+6]",0,1f
    raw read,0,"offset scratch",4096
    testj le,rax,noInput
    raw write,[master],,rax
1:  cmpj e,"word ptr [pollfds+14]",0,2f
    raw read,[master],"offset scratch",MAX
    testj le,rax,hangup
    raw write,1,,rax
2:  cmpj e,"word ptr [pollfds+22]",0,pollLoop
    mov edi,[pollfds+16]
    raw read,,"offset scratch",128
    jmp resize
noInput:
    mov dword ptr [pollfds],-1
    jmp 1b
hangup:
    cmpj ne,"qword ptr [detach]",0,done
    raw ioctl,0,TCSETSW,"offset termSaved"
done:
    ret
# Ctrl-C belongs to the workload; its monitors must outlive it.
ignoreKeys:
.irp signal,2,3
    raw rt_sigaction,\signal,"offset ignore",0,8
.endr
    ret
