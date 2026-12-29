# Containers share their image through overlayfs. A layered container holds
#   lower -> ../../images/IMAGE/root    upper/  work/  root/ (mount point)
# and its merged root is only ever mounted in private mount namespaces.
# Containers without a lower link keep a complete copy in root/ instead.
.equ MS_PRIVATE_REC,0x44000
.equ MNT_DETACH,2
.lcomm imagePath,256
.section .rodata
overlay: .asciz "overlay"
readWrite: .asciz "lowerdir=lower,upperdir=upper,workdir=work,userxattr"
# A separate read-only view is safe while the container runs.
snapshot: .asciz "lowerdir=upper:lower,userxattr"
.text
# mountRoot(options) mounts the current directory's container for this process
# and its children. Returns zero on success or when there are no layers.
mountRoot:
    call enterUser
    mov r8,rdi
    raw readlink,"offset lower","offset scratch",1
    testj s,rax,1f
    sys unshare,CLONE_NEWNS
    lit rsi,"/"
    mov r9,r8
    sys mount,0,,0,MS_PRIVATE_REC,0
    raw mount,"offset overlay","offset root","offset overlay",0,r9
    ret
1:  xor eax,eax
    ret
# requireRoot(options) is mountRoot for containers known to have mounted before.
requireRoot:
    call mountRoot
    testj s,rax,fail
    ret
# Name the lower link's target for image rdi.
layerTarget:
    mov r8,rdi
    lit rsi,"../../images/"
    invoke append,"offset imagePath"
    invoke append,,r8
    lit rsi,"/root"
    jmp append
# newLayer(image, container name) stages a container and mounts its root.
# The shared image lock lasts as long as the container's processes. Returns
# the length of the default command in rbx.
newLayer:
    push rsi
    push rdi
    mov rsi,rdi
    invoke resource,"offset images"
    push rax
    raw flock,rax,LOCK_SH|LOCK_NB
    testj s,rax,busy
    sys fchdir
    invoke optionalFile,"offset cmd","offset defaults"
    mov rbx,rax
    sys openat,[rsp],"offset root",DIR
    mov [source],rax
    pop rax
    pop rdi
    call layerTarget
    pop rsi
    invoke stage,"offset containers"
    sys mkdir,"offset upper",0755
    sys mkdir,"offset work",0700
    sys symlink,"offset imagePath","offset lower"
    invoke mountRoot,"offset readWrite"
    testj s,rax,1f
    ret
1:  sys unlink,"offset lower"   # no overlay support here, copy the image
    jmp copySource
# Refuse to remove image [name] while any container is layered on it.
imageUnused:
    invoke layerTarget,[name]
    sys openat,[base],"offset containers",DIR
    invoke walk,rax,0,"offset checkLayer"
    ret
checkLayer:
    raw openat,r12,r14,DIR
    testj s,rax,1f              # removed since it was listed
    mov r13,rax
    mov byte ptr [scratch],0
    raw readlinkat,r13,"offset lower","offset scratch",255
    testj s,rax,2f
    mov byte ptr [scratch+rax],0
2:  raw close,r13
    invoke equal,"offset scratch","offset imagePath"
    je imageUsed
1:  ret
imageUsed:  die "a container uses this image, remove the container first"
# Record the mounted root's identity for verifyRoot.
recordRoot:
    sys stat,"offset root","offset scratch"
    invoke putFile,"offset identity","offset scratch",16
    ret
