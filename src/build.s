# Strict scratch build. COPY names a single direct child of the context.
.lcomm recipe,MAX+8
do_build:
    next rbx
    match rbx,buildTag,-t
    jmp badArgs
buildTag:
    next r12
    next r13
    sys openat,[cwd],r13,DIR
    sys fchdir,rax
    lit rdi,"Dockerfile"
    invoke readSmall,,"offset recipe"
    cmpj ae,rax,MAX,badArgs
    lit rsi,"FROM scratch\nCOPY "
    invoke prefix,"offset recipe"
    jne badRecipe
    mov rbx,rdi
    invoke split,,32
    testj z,rdi,badRecipe
    lit rsi,"/\n"
    call prefix
    jne badRecipe
    mov r14,rdi
    invoke valid,rbx
    inc qword ptr [foreign]
    sys open,rbx,DIR
    invoke stageCopy,"offset images",r12
    cmpj e,"byte ptr [r14]",0,publishPrint
    lit rsi,"CMD "
    invoke prefix,r14
    jne badRecipe
    mov rbx,rdi
    invoke split,,10
    testj z,rdi,1f
    cmpj ne,"byte ptr [rdi]",0,badRecipe
1:  invoke length,rbx
    lea r12,[rax+1]
    mov rdi,rbx
2:  invoke split,,32
    testj nz,rdi,2b
    invoke putFile,"offset cmd",rbx,r12
    jmp publishPrint
badRecipe:  die "expected FROM scratch, COPY DIR / and optional CMD executable args"
