.include "src/abi.s"
# Helpers preserve rbx, rbp and r12-r15. r15 walks command arguments.
.macro match reg,label,words:vararg
.irp word,\words
    lit rsi,"\word"
    invoke equal,\reg
    je \label
.endr
.endm
.macro next reg
    mov \reg,[r15]
    add r15,8
    testj z,\reg,badArgs
.endm
.macro switch reg,slot,resume,words:vararg
    match \reg,.Lset\@,\words
    jmp .Lskip\@
.Lset\@:
    mov byte ptr [\slot],1
    jmp \resume
.Lskip\@:
.endm
.macro say val
    lit rdi,"\val"
    call print
.endm
.macro die val
    lit rsi,"\val"
    jmp fatal
.endm
.equ DIR,0x30000
.equ CREATE,0x20241
.equ EXCL,0x200c1
.equ MAX,65536
vars home,cwd,base,name,entity,quiet,showAll,force
.lcomm store,4096
.lcomm scratch,MAX+1
.lcomm storeStat,144
.section .rodata
usage: .incbin "help.txt"
.byte 0
dot: .asciz "."
.irp entry,root,images,containers,volumes,cmd
\entry: .asciz "\entry"
.endr
cfg: .asciz "config"
pidfile: .asciz "pid"
statusfile: .asciz "status"
logfile: .asciz "log"
.text
.global _start
_start:
    cld
    lea r15,[rsp+24]
    mov rax,[rsp]
    lea rbx,[rsp+rax*8+16]
    mov r14,[rsp+16]
    testj z,r14,help
    match r14,help,--help,help,-h
    match r14,version,--version,version
    # Keep private directory fds out of guest stdin, stdout and stderr.
    sys 436,3,0xffffffff,0
1:  lit rdi,"/dev/null"
    sys 2,,2
    cmpj b,eax,3,1b
    raw 3,rax
    sys 2,"offset dot",0x90000
    mov [cwd],rax
envLoop:
    mov r12,[rbx]
    testj z,r12,defaultStore
    add rbx,8
    lit rsi,"RIVET_HOME="
    invoke prefix,r12
    je customStore
    lit rsi,"HOME="
    invoke prefix,r12
    jne envLoop
    mov [home],rdi
    jmp envLoop
defaultStore:
    cmpj e,"qword ptr [home]",0,badHome
    invoke append,"offset store",[home]
    lit rsi,"/.rivet"
    call append
    mov edi,offset store
customStore:
    cmpj ne,"byte ptr [rdi]",'/',badHome
    raw 83,,0700
    sys 2,,DIR
    mov [base],rax
    sys 81,rax
    sys 5,[base],"offset storeStat"
    sys 79,"offset store",4096
.irp dir,containers,volumes,images
    raw 83,"offset \dir",0700
.endr
    mov r13d,offset images
    match r14,newContainer,run,create
    match r14,removeNamed,rmi
    match r14,list,images
    match r14,cloneResource,tag
.irp op,import,ps,save,load,build,volume,commit,cp
    match r14,do_\op,\op
.endr
    match r14,existing,start,restart,stop,kill,pause,unpause,wait,logs,inspect,rm,exec,rename,export
    die "unknown command, see rivet --help"
badHome:  die "set HOME or RIVET_HOME to an absolute directory"
version:
    say "Rivet 1.0 linux/amd64 (standalone)\n"
    jmp ok
help:
    invoke print,"offset usage"
ok:
    raw 60,0
fail:
    neg rax
    invoke decimal,rax
    mov r12,rax
    lit rsi,"rivet: Linux errno ",2
    jmp fatalBody
fatal:
    mov r12,rsi
    lit rsi,"rivet: ",2
fatalBody:
    invoke length,r12
    raw 1,2,r12,rax
    lit rsi,"\n",2
    xor eax,eax
    xchg [stageActive],rax
    testj z,rax,1f
    mov qword ptr [name],offset staging
    call deleteNamed
1:  raw 60,125
badArgs:  die "invalid or missing arguments, see rivet --help"
badName:  die "expected a local name using letters, digits, hyphen, underscore, dot or colon"
busy:  die "resource is in use"
notRunning:  die "container is not running"
.irp module,util,tree,storage,container,runtime,archive,build,copy
    .include "src/\module\().s"
.endr
