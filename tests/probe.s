.include "src/abi.s"
# Guest verifies PID 1, procfs, effective capabilities and fd closure.
.section .rodata
payload: .ascii "persistent\n"
dataPath: .asciz "/data/test"
caps: .ascii "CapEff:\t0000000000000000"
.lcomm data,4096
.text
.global _start
_start:
    cmpj e,"qword ptr [rsp]",1,verify
    mov rbx,[rsp+16]
    mov al,[rbx]
    cmpj e,al,'s',sleep
    cmpj e,al,'w',writeFile
    cmpj e,al,'r',readFile
    cmpj ne,al,'e',fail
    raw 39
    cmpj le,eax,1,fail
    raw 60,17
sleep:
    raw 34
    jmp sleep
writeFile:
    sys 2,"offset dataPath",577,0600
    sys 1,rax,"offset payload",11
    cmpj ne,rax,11,fail
    jmp success
readFile:
    sys 2,"offset dataPath",0
    sys 0,rax,"offset data",11
    cmpj ne,rax,11,fail
    args "offset data","offset payload"
    mov ecx,11
    repe cmpsb
    jne fail
    jmp success
verify:
    raw 39
    cmpj ne,eax,1,fail
    raw 72,3,1
    cmpj ne,eax,-9,fail
    lit rdi,"/proc/self/status"
    sys 2,,0
    sys 0,rax,"offset data",4096
    cmpj l,rax,24,fail
    mov r8d,offset data
    lea r9,[r8+rax-24]
1:  args "offset caps",r8
    mov ecx,24
    repe cmpsb
    je greet
    inc r8
    cmpj be,r8,r9,1b
fail:
    raw 60,99
greet:
    lit rsi,"hello from assembly PID 1\n",1
success:
    raw 60,0
