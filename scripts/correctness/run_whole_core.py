#!/usr/bin/env python3
"""Content-bound builds and strict process/log oracles for packaged or rebuilt firmware."""
from __future__ import annotations
import argparse
import csv
import fcntl
import hashlib
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import time

ROOT = Path(__file__).resolve().parents[2]
FLAGS = ['--cc', '--sv', '--exe', '--Wno-lint', '--Wno-UNOPTFLAT', '--Wno-MODDUP',
         '--top-module', 'tb_top_verilator']
TAIL_FLAGS = ['-CFLAGS', '-std=gnu++14 -O2', '-Wno-BLKANDNBLK', '-Wno-MULTIDRIVEN', '-Wno-COMBDLY']
TB_FILES = ['tb_top_verilator.sv', 'cv32e40p_tb_wrapper.sv', 'tb_riscv/riscv_rvalid_stall.sv',
            'tb_riscv/riscv_gnt_stall.sv', 'mm_ram.sv', 'dp_ram.sv', 'bsbc_rvalid_delay.sv']
BAD = re.compile(r'EXIT FAILURE|%Error|\bFatal\b|\bTIMEOUT\b|TEST\(S\) FAILED|^\s+FAIL\b', re.M)

def sha(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()

def identity(root: Path, tools: dict, assertions: bool) -> dict:
    files = {}
    for folder in ['rtl', 'bhv', 'sva', 'correctness/whole_core/tb']:
        for p in sorted((root/folder).rglob('*')):
            if p.is_file() and p.suffix in {'.sv', '.svh', '.v', '.vh', '.cpp', '.h', '.flist'}:
                files[p.relative_to(root).as_posix()] = sha(p)
    runner=root/'scripts/correctness/run_whole_core.py'
    if runner.is_file():files['scripts/correctness/run_whole_core.py']=sha(runner)
    return dict(schema=2, sources=files, tools=tools, assertions=assertions,
                flags=FLAGS+TAIL_FLAGS, build_environment={key:os.environ.get(key,'') for key in
                ['VERILATOR_ROOT','CFLAGS','CXXFLAGS','CPPFLAGS','LDFLAGS','OPT_FAST','OPT_SLOW','OPT_GLOBAL','MAKEFLAGS']})

def fingerprint(plan: dict) -> str:
    return hashlib.sha256(json.dumps(plan,sort_keys=True).encode()).hexdigest()

def cache_valid(record: dict, plan: dict, build_root: Path) -> bool:
    try:
        exe=Path(record['executable']).resolve()
        exe.relative_to(build_root.resolve())
        return record['fingerprint']==fingerprint(plan) and exe.is_file() and os.access(exe,os.X_OK) and sha(exe)==record['executable_sha256']
    except (KeyError,ValueError,OSError,TypeError):
        return False

def tool_info(name: str) -> dict:
    path=shutil.which(name)
    if not path: raise RuntimeError(f'missing tool: {name}')
    p=Path(path).resolve()
    version=subprocess.check_output([str(p),'--version'],text=True).splitlines()[0]
    return dict(path=str(p),version=version,sha256=sha(p))

def build(root: Path, out: Path, assertions: bool, force: bool) -> tuple[Path,dict]:
    tools={k:tool_info(v) for k,v in [('verilator','verilator'),('cxx',os.environ.get('CXX','g++')),('make','make')]}
    plan=identity(root,tools,assertions);key=fingerprint(plan)
    build_root=out/'build';build_root.mkdir(parents=True,exist_ok=True)
    index=build_root/f'{key}.json'
    if not force and index.is_file():
        try: record=json.loads(index.read_text())
        except (ValueError,OSError): record={}
        if cache_valid(record,plan,build_root):
            print('BUILD_CACHE_VERIFIED',key[:16],flush=True)
            return Path(record['executable']),record
    obj=Path(tempfile.mkdtemp(prefix=key[:16]+'-',dir=build_root))
    command=[tools['verilator']['path']]+FLAGS
    manifest='rtl/cv32e40p_manifest_rel.flist'
    if assertions:
        # Enable the exact assertions in the BSBC ALU without pulling in the
        # upstream UVM and unsupported core SVA sequences. No RTL edits.
        command+=['--assert']
        wrapper=obj/'bsbc_assert_wrapper.sv'
        wrapper.write_text('`define CV32E40P_ASSERT_ON\n`include "'+str(root/'rtl/cv32e40p_alu.sv')+'"\n`undef CV32E40P_ASSERT_ON\n')
        text=(root/manifest).read_text()
        if text.count('rtl/cv32e40p_alu.sv')!=1:raise RuntimeError('expected exactly one ALU file in manifest')
        manifest=str(obj/'assert_manifest.flist')
        Path(manifest).write_text(text.replace('rtl/cv32e40p_alu.sv',str(wrapper)))
    command += ['correctness/whole_core/tb/'+p for p in TB_FILES]
    command += ['-f',manifest,'bhv/cv32e40p_core_log.sv',
                'correctness/whole_core/tb/tb_top_verilator.cpp','--Mdir',str(obj)]+TAIL_FLAGS
    print('BUILD_FRESH',key[:16], 'assertions='+str(assertions),flush=True)
    for name,cmd in [('verilator',command),('make',[tools['make']['path'],'-C',str(obj),'-f','Vtb_top_verilator.mk',f"CXX={tools['cxx']['path']}"])]:
        with (obj/f'{name}.log').open('w') as log:
            p=subprocess.run(cmd,cwd=root,stdout=log,stderr=subprocess.STDOUT)
        if p.returncode:raise RuntimeError(f'{name} failed rc={p.returncode}: {obj/name}.log')
    if plan != identity(root,tools,assertions):raise RuntimeError('build inputs changed during compilation; cache not published')
    exe=obj/'Vtb_top_verilator'
    record=dict(fingerprint=key,plan=plan,executable=str(exe),executable_sha256=sha(exe),command=command)
    tmp=index.with_suffix('.tmp');tmp.write_text(json.dumps(record,indent=2));tmp.replace(index)
    return exe,record

def evaluate(rc: int, text: str, required: str='EXIT SUCCESS', forbidden: str='EXIT FAILURE') -> list[str]:
    reasons=[]
    if rc:reasons.append(f'process exit {rc}')
    if 'EXIT SUCCESS' not in text:reasons.append('missing EXIT SUCCESS')
    if required and not re.search(required,text):reasons.append('missing firmware oracle: '+required)
    if BAD.search(text) or (forbidden and re.search(forbidden,text)):reasons.append('failure marker in log')
    return reasons

def run_one(exe: Path, args: list[str], cwd: Path, log: Path, timeout: float, required='EXIT SUCCESS', forbidden='EXIT FAILURE') -> dict:
    started=time.monotonic()
    with log.open('wb') as f:
        try:
            p=subprocess.run([str(exe)]+args,cwd=cwd,stdout=f,stderr=subprocess.STDOUT,timeout=timeout)
            rc=p.returncode
        except subprocess.TimeoutExpired:rc=124
    text=log.read_text(errors='replace');reasons=evaluate(rc,text,required,forbidden)
    return dict(exit_code=rc,passed=not reasons,reasons=reasons,seconds=round(time.monotonic()-started,3),log=str(log))

def main() -> int:
    ap=argparse.ArgumentParser(description=__doc__)
    ap.add_argument('--assert',dest='assertions',action='store_true')
    ap.add_argument('--rebuild',action='store_true',help='force a fresh build even if inputs match')
    ap.add_argument('--firmware-dir',default='correctness/whole_core/firmware')
    ap.add_argument('--timeout',type=float,default=120)
    ap.add_argument('tests',nargs='*')
    args=ap.parse_args()
    if args.timeout<=0:ap.error('--timeout must be positive')
    fw=(ROOT/args.firmware_dir).resolve();fw.relative_to(ROOT)
    tests=args.tests or sorted(p.name for p in fw.iterdir() if p.is_dir())
    matrix={}
    with (ROOT/'provenance/test_matrix.csv').open(newline='') as f:
        for row in csv.DictReader(f):
            if row['level']=='whole_core':matrix[row['test_name']]=row
    for name in tests:
        if not re.fullmatch(r'[A-Za-z0-9_-]+',name) or name not in matrix:raise RuntimeError(f'unknown test/oracle: {name}')
        image=fw/name/(name+'.hex')
        if not image.is_file():raise RuntimeError(f'missing firmware {image}')
        if len(image.relative_to(ROOT).as_posix().encode())>=128:raise RuntimeError('firmware path exceeds testbench 128-byte limit')
    out=ROOT/'correctness/run_out/whole_core_verified';out.mkdir(parents=True,exist_ok=True)
    # TB writes memory_dump.bin in ROOT, so serialize runs across assertion modes.
    with (out/'runner.lock').open('w') as lock:
        fcntl.flock(lock,fcntl.LOCK_EX)
        exe,record=build(ROOT,out,args.assertions,args.rebuild)
        rundir=out/f'run_{time.time_ns()}';rundir.mkdir()
        results=[]
        for name in tests:
            image=fw/name/(name+'.hex');row=matrix[name]
            result=run_one(exe,['+firmware='+image.relative_to(ROOT).as_posix()],ROOT,rundir/(name+'.log'),args.timeout,row['log_must_contain'],row['log_must_not_contain'])
            result.update(test=name,firmware=str(image),firmware_sha256=sha(image))
            results.append(result)
            print(f"{name:24} {'PASS' if result['passed'] else 'FAIL'} rc={result['exit_code']} {'; '.join(result['reasons'])}",flush=True)
        summary=dict(build_fingerprint=record['fingerprint'],executable_sha256=record['executable_sha256'],assertions=args.assertions,firmware_dir=str(fw),results=results)
        (rundir/'results.json').write_text(json.dumps(summary,indent=2))
        (out/'latest_results.txt').write_text(str(rundir/'results.json')+'\n')
        print('RESULTS',rundir/'results.json')
        return 0 if all(r['passed'] for r in results) else 1

if __name__=='__main__':
    try:raise SystemExit(main())
    except (RuntimeError,ValueError,OSError,subprocess.SubprocessError) as e:
        print('ERROR:',e);raise SystemExit(1)
