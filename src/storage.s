vars stageActive,source,parent,foreign
.lcomm defaults,MAX+8
.data
staging: .ascii ".tmp-"
         .zero 24
.text
# Build in a private directory, then publish with RENAME_NOREPLACE.
stage:
    call enterUser
    mov r8,rdi
    invoke valid,rsi
    mov [name],rsi
    sys openat,[base],r8,DIR
    mov [parent],rax
    raw getpid
    invoke decimal,rax
    invoke append,"offset staging+5",rax
    sys mkdirat,[parent],"offset staging",0700
    inc qword ptr [stageActive]
    sys openat,[parent],"offset staging",DIR
    mov [entity],rax
    sys fchdir,rax
    sys mkdir,"offset root",0755
    ret
publish:
    raw renameat2,[parent],"offset staging",[parent],[name],1
    cmpj e,rax,-17,nameTaken
    testj s,rax,fail
    mov qword ptr [stageActive],0
    ret
nameTaken:  die "that name is already in use"
# Copy a tree from fd rax to a new resource (category rdi, name rsi).
stageCopy:
    mov [source],rax
    call stage
copySource:
    sys open,"offset root",DIR
    push rax
    invoke walk,[source],rax,"offset copyEntry"
    pop rdi
    raw close
    ret
# Linux places argv strings consecutively on the initial user stack.
# Save that NUL-separated range directly, before mutating any arguments.
storeArgs:
    mov r8,rdi
    mov r9,[rsi]
    testj z,r9,2f
1:  mov rdi,[rsi]
    add rsi,8
    cmpj ne,"qword ptr [rsi]",0,1b
    call length
    lea rdx,[rdi+rax+1]
    sub rdx,r9
    cmpj ae,rdx,MAX,badArgs
    args r8,r9
    jmp putFile
2:  ret
do_import:
    next rbx
    next r12
    sys openat,[cwd],rbx,DIR
    inc qword ptr [foreign]
    invoke stageCopy,"offset images",r12
storeDefault:
    invoke storeArgs,"offset cmd",r15
    jmp publishPrint
do_commit:
    mov r13d,offset containers
cloneResource:
    next rbx
    next r12
    invoke cloneRoot,r13,rbx,"offset images"
    testj le,rbx,publishPrint
    invoke putFile,"offset cmd","offset defaults",rbx
publishPrint:
    call publish
    jmp printName
# Copy source category/name to category rdx, name r12. Return default
# command length in rbx (absent in images built without CMD).
cloneRoot:
    push rdx
    call resource
    sys fchdir,rax
    invoke optionalFile,"offset cmd","offset defaults"
    mov rbx,rax
    invoke requireRoot,"offset snapshot"
    sys open,"offset root",DIR
    pop rdi
    invoke stageCopy,,r12
    ret

do_volume:
    next r14
    mov r13d,offset volumes
    match r14,list,ls
    match r14,removeNamed,rm
    match r14,newVolume,create
    jmp badArgs
newVolume:
    invoke stage,r13,[r15]
    jmp publishPrint
removeNamed:
    invoke selectEntity,r13,[r15]
    invoke exclusive,[entity]
    cmpj ne,r13,"offset images",removeEntity
    call imageUnused
removeEntity:
    call deleteNamed
    jmp printName
deleteNamed:
    call enterUser
    raw umount2,"offset root",MNT_DETACH
    mov r12,[parent]
    mov r14,[name]
    jmp deleteDir

do_ps:
    mov r13d,offset containers
list:
    mov rbx,[r15]
    testj z,rbx,listReady
    add r15,8
    switch rbx,showAll,list,-a
    switch rbx,quiet,list,-q
    match rbx,bothFlag,-aq,-qa
    jmp badArgs
bothFlag:
    inc qword ptr [quiet]
    inc qword ptr [showAll]
    jmp list
listReady:
    sys openat,[base],r13,DIR
    invoke walk,rax,r13,"offset listEntry"
    jmp ok
listEntry:
    cmpj e,"byte ptr [r14]",'.',3f
    cmpj ne,r13,"offset containers",2f
    sys openat,r12,r14,DIR
    raw flock,rax,LOCK_EX|LOCK_NB
    call closeKeep
    testj s,rax,1f
    cmpj e,"qword ptr [showAll]",0,3f
    lit rdi,"stopped  "
    jmp 4f
1:  lit rdi,"running  "
4:  cmpj ne,"qword ptr [quiet]",0,2f
    call print
2:  invoke line,r14
3:  ret
