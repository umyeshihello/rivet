.intel_syntax noprefix
# Syscall numbers, used by name in raw and sys.
.macro syscalls name,number,rest:vararg
    .equ SYS_\name,\number
.ifnb \rest
    syscalls \rest
.endif
.endm
syscalls readlink,89,symlink,88,chmod,90,read,0,write,1,open,2,close,3,stat,4,fstat,5,poll,7
syscalls lseek,8,rt_sigaction,13,rt_sigprocmask,14,ioctl,16,dup2,33,pause,34,nanosleep,35
syscalls getpid,39,socket,41,fork,57,execve,59,exit,60,wait4,61,fcntl,72
syscalls flock,73,getcwd,79,chdir,80,fchdir,81,mkdir,83,rmdir,84,unlink,87
syscalls umask,95,getuid,102,getgid,104,setsid,112,setgroups,116,capset,126,pivot_root,155
syscalls prctl,157,chroot,161,mount,165,umount2,166,sethostname,170,getdents64,217,openat,257
syscalls mkdirat,258,mknodat,259,fchownat,260,newfstatat,262,unlinkat,263,linkat,265,symlinkat,266
syscalls readlinkat,267,fchmodat,268,unshare,272,utimensat,280,signalfd4,289,dup3,292,pipe2,293
syscalls setns,308,renameat2,316,memfd_create,319,pidfd_send_signal,424,open_tree,428,move_mount,429,pidfd_open,434
syscalls close_range,436,openat2,437,mount_setattr,442
.equ O_CREAT,0x40
.equ O_NONBLOCK,0x800
.equ O_NOFOLLOW,0x20000
.equ O_CLOEXEC,0x80000
.equ O_PATH,0x200000
.equ DIR,0x30000                # O_DIRECTORY|O_NOFOLLOW
.equ CREATE,0x20241             # O_WRONLY|O_CREAT|O_TRUNC|O_NOFOLLOW
.equ EXCL,0x200c1               # O_WRONLY|O_CREAT|O_EXCL|O_NOFOLLOW
.equ S_IFMT,0xf000
.equ S_IFIFO,0x1000
.equ S_IFDIR,0x4000
.equ S_IFREG,0x8000
.equ S_IFLNK,0xa000
.equ RESOLVE_IN_ROOT,0x10       # confine openat2 to its directory
.equ LOCK_SH,1
.equ LOCK_EX,2
.equ LOCK_NB,4
.equ AT_FDCWD,-100
.equ AT_NOFOLLOW,0x100
.equ AT_EMPTY_PATH,0x1000
.equ AT_REMOVEDIR,0x200
.equ ST_MODE,24                 # struct stat offsets
.equ ST_UID,28
.equ ST_GID,32
.equ ST_SIZE,48
.equ ST_ATIME,72
.equ ST_MTIME,88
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
    mov eax,SYS_\n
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
    raw write,\fd,,.Llen\@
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
