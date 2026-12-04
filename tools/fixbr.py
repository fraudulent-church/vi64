import subprocess, re, sys
files = ['src/a_core.asm','src/b_store.asm','src/c_files.asm','src/d_normal.asm','src/e_ex.asm']
inv = {'beq':'bne','bne':'beq','bcc':'bcs','bcs':'bcc','bmi':'bpl','bpl':'bmi','bvc':'bvs','bvs':'bvc'}
for it in range(60):
    r = subprocess.run(['./build.sh'], capture_output=True, text=True)
    out = r.stdout + r.stderr
    m = re.search(r'line (\d+): branch out of range', out)
    if not m:
        print(out); break
    n = int(m.group(1))
    # map to source file
    for f in files:
        txt = open(f).read()
        L = txt.split('\n')
        cnt = len(L) - (1 if txt.endswith('\n') else 0)
        if n <= cnt:
            break
        n -= cnt
    line = L[n-1]
    mm = re.match(r'^(\S*)(\s+)(b\w\w)\s+(\S+)(.*)$', line)
    lab, ws, op, tgt, rest = mm.groups()
    new = [f"{lab}{ws}{inv[op]} +", f"        jmp {tgt}{rest}", "+"]
    L[n-1:n] = new
    open(f,'w').write('\n'.join(L))
    print("fixed", f, n, line.strip())
