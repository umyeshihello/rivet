.lcomm number,48
# prefix returns ZF and advances rdi over the matched prefix.
prefix:
    mov al,[rsi]
    testj z,al,1f
    cmpj ne,[rdi],al,1f
    inc rdi
    inc rsi
    jmp prefix
1:  ret
equal:
    call prefix
    jne 1f
    cmp byte ptr [rdi],0
1:  ret
length:
    xor eax,eax
1:  cmpj e,"byte ptr [rdi+rax]",0,2f
    inc rax
    jmp 1b
2:  ret
print:
    invoke length,,rdi
    mov rdx,rax
    mov edi,1
writeAll:
    testj z,rdx,2f
1:  raw write
    cmpj e,rax,-4,1b
    testj le,rax,fail
    add rsi,rax
    sub rdx,rax
    jnz 1b
2:  ret
line:
    call print
    say "\n"
    ret
# append a bounded string to a 4K path, rdi points to its current end.
append:
    mov ecx,2048
1:  lodsb
    mov [rdi],al
    testj z,al,2f
    inc rdi
    loop 1b
    jmp badArgs
2:  ret
decimal:
    lea rsi,[number+39]
    mov byte ptr [rsi],0
    mov rax,rdi
    mov ecx,10
1:  xor edx,edx
    div rcx
    add dl,48
    dec rsi
    mov [rsi],dl
    testj nz,rax,1b
    mov rax,rsi
    mov edx,offset number+39
    sub rdx,rsi
    ret
# parseNumber(text, base, field width) stops after a space or NUL.
parseNumber:
    xor eax,eax
    mov rcx,rdx
1:  movzx edx,byte ptr [rdi]
    inc rdi
    testj z,edx,2f
    cmpj e,edx,32,2f
    sub edx,48
    cmpj ae,edx,esi,badNumber
    imul rax,rsi
    add rax,rdx
    loop 1b
2:  ret
badNumber:  die "expected a number"
.section .rodata
allowed: .ascii "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-_.:"
.equ allowedLen,.-allowed
.text
valid:
    testj z,rdi,badArgs
    cmpj e,"byte ptr [rdi]",'.',badName
    mov rdx,rdi
    call length
    dec rax
    cmpj ae,rax,127,badName
1:  mov al,[rdx]
    mov edi,offset allowed
    mov ecx,allowedLen
    repne scasb
    jne badName
    inc rdx
    cmpj ne,"byte ptr [rdx]",0,1b
    ret
# selectEntity keeps the parent fd for rename/remove. resource returns
# only the resource fd. Both validate the last component before openat.
selectEntity:
    mov [name],rsi
    call openPair
    mov [entity],rax
    mov [parent],rdi
    ret
resource:
    call openPair
closeKeep:
    push rax
    raw close
    pop rax
    ret
openPair:
    mov r8,rdi
    invoke valid,rsi
    mov r9,rsi
    sys openat,[base],r8,DIR
    sys openat,rax,r9,DIR
    ret
openRoot:
    call resource
    sys openat,rax,"offset root",DIR
    mov [source],rax
    call closeKeep
    jmp enterUser
exclusive:
    raw flock,,LOCK_EX|LOCK_NB
    testj s,rax,busy
    ret
readSmall:
    call optionalFile
    testj s,rax,fail
    ret
optionalFile:
    mov r8,rsi
    raw open,,O_NOFOLLOW
    testj s,rax,1f
    sys read,rax,r8,MAX
    mov byte ptr [rsi+rax],0
    jmp closeKeep
1:  ret
putNumber:
    push rdi
    invoke decimal,rsi
    pop rdi
putFile:
    mov r8,rsi
    mov r9,rdx
    sys open,,CREATE,0600
    invoke writeAll,rax,r8,r9
    sys close
    ret
# Split at byte sil. Return the next field in rdi, or NULL.
split:
    testj z,rdi,1f
    cmpj e,"byte ptr [rdi]",0,1f
    inc rdi
    cmpj ne,"byte ptr [rdi-1]",sil,split
    mov byte ptr [rdi-1],0
    ret
1:  xor edi,edi
    ret
