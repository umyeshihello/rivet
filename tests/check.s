.include "src/abi.s"
# Run the real executable with a private store and no host command search.
.data
binary: .asciz "./rivet"
envp: .quad store,emptyPath,0
emptyPath: .asciz "PATH="
store: .ascii "RIVET_HOME="
directory: .ascii "/tmp/rivet-check-"
suffix: .zero 20
vars status
.text
.macro scenario expected,params:vararg
.pushsection .rodata
.Largs\@: .quad binary
.irp p,\params
    .quad 987f
.pushsection .data
987: .asciz "\p"
.popsection
.endr
    .quad 0
.popsection
    mov r12d,offset .Largs\@
    mov r13d,\expected<<8
    call run
.endm
.global _start
_start:
    raw getpid
    mov edi,offset suffix
    mov ecx,10
1:  xor edx,edx
    div ecx
    add dl,48
    mov [rdi],dl
    inc rdi
    testj nz,eax,1b
    sys mkdir,"offset directory",0700
    mov r14,-1
    scenario 0,build,-t,tiny,tests
    scenario 0,run,--rm,tiny
    scenario 0,volume,create,disk
    scenario 0,run,--rm,-v,disk:/data,tiny,/probe,write
    scenario 0,run,--rm,-v,disk:/data:ro,tiny,/probe,read
    scenario 99,run,--rm,-v,disk:/data:ro,tiny,/probe,write
    scenario 0,create,--name,created,tiny
    scenario 0,rename,created,renamed
    scenario 0,cp,help.txt,renamed:/copied
    scenario 0,start,-a,renamed
    scenario 125,rmi,tiny
    scenario 0,rm,renamed
    scenario 0,run,--name,worker,-d,tiny,/probe,sleep
    scenario 17,exec,worker,/probe,exec
    scenario 0,cp,help.txt,worker:/running
    scenario 125,cp,help.txt,worker:/running
    scenario 0,pause,worker
    scenario 0,unpause,worker
    scenario 0,kill,worker
    scenario 0,wait,worker
    scenario 0,logs,-f,worker
    scenario 0,commit,worker,snapshot
    scenario 0,rm,worker
    scenario 0,volume,rm,disk
    # Share one anonymous tar stream across the save/load children.
    sys memfd_create,"offset binary",0
    mov r15,rax
    mov r14d,1
    scenario 0,save,tiny
    sys lseek,r15,0,0
    xor r14d,r14d
    scenario 0,load,restored,/probe
    mov r14,-1
    scenario 0,run,--rm,restored
    scenario 0,rmi,restored
    # A gzip layer with a hard link and a path beyond the ustar name field.
    lit rdi,"tests/layer.tar.gz"
    sys open,,0
    mov r15,rax
    xor r14d,r14d
    scenario 0,load,layer,/hard
    mov r14,-1
    scenario 0,run,--rm,layer
    scenario 0,run,--rm,-w,/created/dir,layer,/deep/link
    scenario 0,rmi,layer
    scenario 0,rmi,snapshot
    scenario 0,rmi,tiny
    sys chdir,"offset directory"
.irp path,images,containers,volumes
    lit rdi,"\path"
    sys rmdir
.endr
    sys rmdir,"offset directory"
    lit rsi,"assembly integration passed\n",1
    raw exit,0
run:
    sys fork
    jz child
    sys wait4,rax,"offset status",0,0
    cmpj ne,r13d,[status],fail
    ret
child:
    testj s,r14,execute
    sys dup2,r15,r14
execute:
    raw execve,"offset binary",r12,"offset envp"
fail:
    lit rsi,"assembly integration failed\n",2
    raw exit,1
