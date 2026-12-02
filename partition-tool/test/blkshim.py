#!/usr/bin/env python3
"""Test harness only: run a command under ptrace and make the block-size
ioctls (BLKGETSIZE, BLKGETSIZE64, BLKSSZGET) on the regular file whose path ends with an argv[1] suffix succeed with the
file's real size in 512-byte sectors (the bundled Android sgdisk reads
st_size of regular files as 32 bit, so it cannot size a 62 GB image file).
Usage: blkshim.py <image-file> cmd args...   (x86_64 hosts only)"""
import ctypes, os, sys, struct, signal
libc = ctypes.CDLL(None, use_errno=True)
libc.ptrace.restype = ctypes.c_long
libc.ptrace.argtypes = [ctypes.c_long, ctypes.c_long, ctypes.c_void_p, ctypes.c_void_p]
TRACEME, PEEKDATA, POKEDATA, CONT, GETREGS, SETREGS, SYSCALL, SETOPTIONS = 0, 2, 5, 7, 12, 13, 24, 0x4200
O_TRACESYSGOOD, O_TRACEFORK, O_TRACEVFORK, O_TRACECLONE, O_TRACEEXEC = 1, 2, 4, 8, 16
SYS_ioctl = 16
# host ioctl numbers -> value written (sectors, bytes, sector size)
FAKE = {0x1260: 'sectors', 0x80081272: 'bytes', 0x1268: 'ssz'}
class Regs(ctypes.Structure):
    _fields_ = [(n, ctypes.c_ulonglong) for n in (
        'r15 r14 r13 r12 rbp rbx r11 r10 r9 r8 rax rcx rdx rsi rdi orig_rax rip cs '
        'eflags rsp ss fs_base gs_base ds es fs gs').split()]
img = os.path.realpath(sys.argv[1]); sectors = os.stat(img).st_size // 512
pid = os.fork()
if pid == 0:
    libc.ptrace(TRACEME, 0, None, None); os.kill(os.getpid(), signal.SIGSTOP)
    os.execvp(sys.argv[2], sys.argv[2:])
os.waitpid(pid, 0)
opts = O_TRACESYSGOOD | O_TRACEFORK | O_TRACEVFORK | O_TRACECLONE | O_TRACEEXEC
libc.ptrace(SETOPTIONS, pid, None, opts)
libc.ptrace(SYSCALL, pid, None, None)
insys, rc, faked = {}, 0, 0
while True:
    try: t, st = os.waitpid(-1, 0x40000000)
    except ChildProcessError: break
    if os.WIFEXITED(st) or os.WIFSIGNALED(st):
        if t == pid: rc = os.WEXITSTATUS(st) if os.WIFEXITED(st) else 128 + os.WTERMSIG(st)
        insys.pop(t, None); continue
    sig = os.WSTOPSIG(st); inject = 0
    if sig == (signal.SIGTRAP | 0x80):
        r = Regs(); libc.ptrace(GETREGS, t, None, ctypes.byref(r))
        if not insys.get(t):
            insys[t] = True
        else:
            insys[t] = False
            if r.orig_rax == SYS_ioctl and r.rsi in FAKE and r.rax == (-25 & (2**64-1)):
                try: path = os.readlink(f'/proc/{t}/fd/{r.rdi}')
                except OSError: path = ''
                if path == img:
                    kind = FAKE[r.rsi]
                    if kind == 'ssz':  # int: keep the upper 4 bytes of the word
                        old = libc.ptrace(PEEKDATA, t, ctypes.c_void_p(r.rdx), None) & ~0xffffffff
                        val = old | 512
                    else:
                        val = sectors if kind == 'sectors' else sectors * 512
                    libc.ptrace(POKEDATA, t, ctypes.c_void_p(r.rdx), ctypes.c_void_p(val))
                    r.rax = 0; libc.ptrace(SETREGS, t, None, ctypes.byref(r)); faked += 1
    elif sig == signal.SIGTRAP or (st >> 16):
        pass
    elif sig == signal.SIGSTOP and t not in insys:
        insys[t] = False
    else:
        inject = sig
    libc.ptrace(SYSCALL, t, None, ctypes.c_void_p(inject))
print(f'blkshim: block ioctls faked {faked} times ({sectors} sectors)', file=sys.stderr)
sys.exit(rc)
