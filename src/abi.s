.intel_syntax noprefix
# Linux x86-64. Slots left blank preserve registers. Assign left to right.
.macro arg reg,value
.ifnb \value
    mov \reg,\value
.endif
.endm
.macro args a,b,c
    arg rdi,"\a"
    arg rsi,"\b"
    arg rdx,"\c"
.endm
.macro invoke fn,params:vararg
    args \params
    call \fn
.endm
.macro raw n,a,b,c,d,e
    args "\a","\b","\c"
    arg r10,"\d"
    arg r8,"\e"
    mov eax,\n
    syscall
.endm
# Checked calls also leave ZF set for a zero result (e.g. the child of fork).
.macro sys params:vararg
    raw \params
    test rax,rax
    js fail
.endm
# With an fd, load the string into rsi and write its assembly-time length.
.macro lit reg,val,fd
.pushsection .rodata
.Ls\@: .asciz "\val"
.set .Llen\@,.-.Ls\@-1
.popsection
    lea \reg,[rip+.Ls\@]
.ifnb \fd
    raw 1,\fd,,.Llen\@
.endif
.endm
.macro vars names:vararg
.irp var,\names
    .lcomm \var,8
.endr
.endm
# Fused compare/branch notation uses the usual x86 condition suffixes.
.macro cmpj cc,left,right,target
    cmp \left,\right
    j\cc \target
.endm
.macro testj cc,reg,target
    test \reg,\reg
    j\cc \target
.endm
