# Tar streams. Writes ustar with GNU long-name records; reads ustar, GNU and
# PAX paths, hard links and gzip compression.
.lcomm header,512
.lcomm zeros,1024
.lcomm tarPath,8192
.lcomm tarLink,8192
.lcomm entryStat,144
vars tarEnd,longPath,longLink
do_save:
    invoke openRoot,"offset images",[r15]
    mov rax,[source]
    jmp emitArchive
exportRoot:
    invoke requireRoot,"offset snapshot"
    sys open,"offset root",DIR
emitArchive:
    mov qword ptr [tarEnd],offset tarPath
    invoke walk,rax,0,"offset archiveEntry"
    invoke writeAll,1,"offset zeros",1024
    jmp ok

# Store rax as a NUL-terminated octal field.
.macro field pos,width
    mov edi,offset header+\pos+\width-1
    mov ecx,\width
    call octal
.endm
octal:
1:  mov dl,al
    and dl,7
    add dl,48
    mov [rdi],dl
    dec rdi
    shr rax,3
    loop 1b
    testj nz,rax,badArchive
    ret
checksum:
    mov rax,0x2020202020202020
    mov [header+148],rax
    xor eax,eax
    mov ecx,512
1:  movzx edx,byte ptr [header+rcx-1]
    add eax,edx
    loop 1b
    ret
clearHeader:
    mov edi,offset header
    xor eax,eax
    mov ecx,64
    rep stosq
    ret
# Copy at most one unterminated 100-byte name field.
nameField:
    mov ecx,100
1:  lodsb
    testj z,al,2f
    stosb
    loop 1b
2:  ret
writeHeader:
    lit rsi,"ustar"
    invoke append,"offset header+257"
    mov word ptr [header+263],0x3030
    call checksum
    field 148,6
    mov byte ptr [header+154],0
    invoke writeAll,1,"offset header",512
    ret
# writePadding(size) completes the final 512-byte block.
writePadding:
    mov rdx,rdi
    neg rdx
    and edx,511
    invoke writeAll,1,"offset zeros"
    ret
# longRecord(string, type) precedes an entry whose name exceeds its field.
longRecord:
    push rbx
    mov rbx,rdi
    call length
    cmpj be,rax,100,1f
    inc rax
    push rax
    call clearHeader
    mov [header+156],sil
    lit rsi,"././@LongLink"
    invoke append,"offset header"
    mov rax,[rsp]
    field 124,11
    call writeHeader
    invoke writeAll,1,rbx,[rsp]
    pop rdi
    call writePadding
1:  pop rbx
    ret
.macro typeFlag format,flag
    cmpj ne,ebx,\format,1f
    mov cl,\flag
1:
.endm
archiveEntry:
    push rbx
    push qword ptr [tarEnd]
    mov ebx,eax
    xor ecx,ecx
    typeFlag S_IFREG,'0'
    typeFlag S_IFDIR,'5'
    typeFlag S_IFLNK,'2'
    typeFlag S_IFIFO,'6'
    testj z,ecx,tarDone         # sockets have no tar representation
    push rcx
    invoke length,r14
    add rax,[tarEnd]
    cmpj ae,rax,"offset tarPath+4096",badArchive
    invoke append,[tarEnd],r14
    mov [tarEnd],rdi
    mov byte ptr [tarLink],0
    cmpj ne,ebx,S_IFLNK,1f
    sys readlinkat,r12,r14,"offset tarLink",4095
    mov byte ptr [tarLink+rax],0
1:  invoke longRecord,"offset tarLink",'K'
    invoke longRecord,"offset tarPath",'L'
    call clearHeader
    invoke nameField,"offset header","offset tarPath"
    invoke nameField,"offset header+157","offset tarLink"
    pop rcx
    mov [header+156],cl
    mov eax,[rbp+ST_MODE]
    and eax,07777
    field 100,7
    mov eax,[rbp+ST_UID]
    field 108,7
    mov eax,[rbp+ST_GID]
    field 116,7
    xor eax,eax
    cmpj ne,ebx,S_IFREG,2f
    mov rax,[rbp+ST_SIZE]
2:  field 124,11
    mov rax,[rbp+ST_MTIME]
    field 136,11
    call writeHeader
    cmpj e,ebx,S_IFDIR,tarDirectory
    cmpj ne,ebx,S_IFREG,tarDone
    sys openat,r12,r14,O_NOFOLLOW|O_NONBLOCK
    invoke exactCopy,1,rax,[rbp+ST_SIZE]
    raw close,r9
    invoke writePadding,[rbp+ST_SIZE]
    jmp tarDone
tarDirectory:
    mov rdi,[tarEnd]
    mov byte ptr [rdi],'/'
    inc qword ptr [tarEnd]
    call descend
tarDone:
    pop qword ptr [tarEnd]
    pop rbx
    ret

badArchive:  die "invalid, truncated or unsupported tar archive"
# exactRead(ignored, buffer, size) from stdin
exactRead:
    testj z,rdx,2f
1:  sys read,0
    jz badArchive
    add rsi,rax
    sub rdx,rax
    jnz 1b
2:  ret
skipPadding:
    mov rdx,[entryStat+ST_SIZE]
    neg rdx
    and edx,511
    invoke exactCopy,-1,0
    ret
# Paths and link targets resolve as if the new image were the root.
.data
parentHow: .quad O_PATH|O_CLOEXEC|0x10000,0,RESOLVE_IN_ROOT
linkHow: .quad O_PATH|O_CLOEXEC|O_NOFOLLOW,0,RESOLVE_IN_ROOT
fdPath: .ascii "/proc/self/fd/"
        .zero 24
.text
do_load:
    next rbx
    invoke stage,"offset images",rbx
    sys open,"offset root",DIR
    mov [source],rax
    call openInput
loadEntry:
    invoke exactRead,,"offset header",512
    cmpj e,"byte ptr [header]",0,loadEnd
    invoke parseNumber,"offset header+148",8,8
    mov rbx,rax
    call checksum
    cmpj ne,eax,ebx,badArchive
.macro number pos,width,slot
    invoke parseNumber,"offset header+\pos",8,\width
    mov [entryStat+\slot],eax
.endm
    number 100,8,ST_MODE
    number 108,8,ST_UID
    number 116,8,ST_GID
    invoke parseNumber,"offset header+124",8,12
    mov [entryStat+ST_SIZE],rax
    invoke parseNumber,"offset header+136",8,12
    mov [entryStat+ST_ATIME],rax
    mov [entryStat+ST_MTIME],rax
    mov r14b,[header+156]
    cmpj e,r14b,'L',loadLongPath
    cmpj e,r14b,'K',loadLongLink
    cmpj e,r14b,'x',loadPax
    cmpj e,r14b,'g',loadSkip
    # Terminate link name, prefix and name, whose fields may be full.
    mov al,[header+262]
    mov byte ptr [header+257],0
    mov byte ptr [header+500],0
    mov byte ptr [header+100],0
    cmpj ne,"qword ptr [longPath]",0,2f
    mov edi,offset tarPath
    testj nz,al,1f              # only POSIX headers have a prefix
    cmpj e,"byte ptr [header+345]",0,1f
    invoke append,,"offset header+345"
    lit rsi,"/"
    call append
1:  invoke append,,"offset header"
2:  cmpj ne,"qword ptr [longLink]",0,3f
    invoke append,"offset tarLink","offset header+157"
3:  xor eax,eax
    mov [longPath],rax
    mov [longLink],rax
    # Split the last component and pin its parent beneath the staging root.
    invoke length,"offset tarPath"
    testj z,rax,badArchive
    lea rbx,[tarPath+rax-1]
    cmpj ne,"byte ptr [rbx]",'/',4f
    mov byte ptr [rbx],0
4:  mov esi,offset dot
5:  cmpj be,rbx,"offset tarPath",6f
    dec rbx
    cmpj ne,"byte ptr [rbx]",'/',5b
    mov byte ptr [rbx],0
    inc rbx
    mov esi,offset tarPath
6:  sys openat2,[source],,"offset parentHow",24
    mov r12,rax
    match rbx,badArchive,..
    match rbx,loadNext,.
    cmpj e,r14b,'5',loadDir
    cmpj e,r14b,'2',loadSymlink
    cmpj e,r14b,'1',loadHardLink
    cmpj e,r14b,'6',loadFifo
    cmpj e,r14b,'3',loadNext    # device nodes need privilege, /dev is ours
    cmpj e,r14b,'4',loadNext
    testj z,r14b,loadFile
    cmpj e,r14b,'7',loadFile
    cmpj ne,r14b,'0',badArchive
loadFile:
    sys openat,r12,rbx,EXCL,0600
    invoke exactCopy,rax,0,[entryStat+ST_SIZE]
    sys close
    call skipPadding
loadStamp:
    invoke stamp,r12,rbx,"offset entryStat"
loadNext:
    raw close,r12
    jmp loadEntry
loadDir:
    raw mkdirat,r12,rbx,0700
    cmpj e,rax,-17,loadStamp
    testj s,rax,fail
    jmp loadStamp
loadSymlink:
    or dword ptr [entryStat+ST_MODE],S_IFLNK
    sys symlinkat,"offset tarLink",r12,rbx
    jmp loadStamp
loadFifo:
    sys mknodat,r12,rbx,S_IFIFO|0600,0
    jmp loadStamp
loadHardLink:
    sys openat2,[source],"offset tarLink","offset linkHow",24
    push rax
    invoke decimal,rax
    invoke append,"offset fdPath+14",rax
    sys linkat,AT_FDCWD,"offset fdPath",r12,rbx,0x400
    pop rdi
    raw close
    jmp loadNext
loadEnd:
    call closeInput
    jmp storeDefault

# Records that describe the entry after them.
.macro longName label,flag,buffer
\label:
    inc qword ptr [\flag]
    mov rdx,[entryStat+ST_SIZE]
    cmpj ae,rdx,4096,badArchive
    mov byte ptr [\buffer+rdx],0
    invoke exactRead,,"offset \buffer"
    call skipPadding
    jmp loadEntry
.endm
longName loadLongPath,longPath,tarPath
longName loadLongLink,longLink,tarLink
loadSkip:
    invoke exactCopy,-1,0,[entryStat+ST_SIZE]
    call skipPadding
    jmp loadEntry
# PAX records are "LENGTH key=value\n". Only names matter here.
loadPax:
    mov r13,[entryStat+ST_SIZE]
    cmpj ae,r13,MAX,badArchive
    invoke exactRead,,"offset recipe",r13
    call skipPadding
    mov r12d,offset recipe
    add r13,r12
paxRecord:
    cmpj ae,r12,r13,loadEntry
    invoke parseNumber,r12,10,8
    testj z,rax,badArchive
    add r12,rax
    cmpj a,r12,r13,badArchive
    mov byte ptr [r12-1],0
    mov rbx,rdi
    lit rsi,"path="
    invoke prefix,rbx
    jne 1f
    inc qword ptr [longPath]
    mov rsi,rdi
    invoke append,"offset tarPath"
    jmp paxRecord
1:  lit rsi,"linkpath="
    invoke prefix,rbx
    jne paxRecord
    inc qword ptr [longLink]
    mov rsi,rdi
    invoke append,"offset tarLink"
    jmp paxRecord
