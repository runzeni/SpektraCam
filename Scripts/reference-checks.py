#!/usr/bin/env python3
"""Run upstream runtime tests without its desktop GUI or LUT authoring tests."""
import os,pathlib,subprocess,sys
ROOT=pathlib.Path(__file__).resolve().parents[1]
LOCAL=ROOT.parents[1]/'_Workspace/SpektraCam_Local/Upstream'
UPSTREAM=pathlib.Path(os.environ.get('SPEKTRACAM_UPSTREAM') or (LOCAL/'upstream' if (LOCAL/'upstream').is_dir() else ROOT/'Reference/upstream'))
VENV=pathlib.Path(os.environ.get('SPEKTRACAM_VENV') or (LOCAL/'.venv' if (LOCAL/'.venv').is_dir() else ROOT/'Reference/.venv'))
RESULT=pathlib.Path(os.environ.get('SPEKTRACAM_RESULTS') or (LOCAL/'results' if LOCAL.is_dir() else ROOT/'Reference/results'));RESULT.mkdir(parents=True,exist_ok=True)
env=os.environ.copy();env['PYTHONPATH']=str(UPSTREAM/'src');env['MPLBACKEND']='Agg';env['NUMBA_NUM_THREADS']='4'
args=[str(VENV/'bin/python'),'-m','pytest',str(UPSTREAM/'tests'), '--ignore='+str(UPSTREAM/'tests/gui'),'--ignore='+str(UPSTREAM/'tests/lut_creator'),'-q','--disable-warnings','--junitxml='+str(RESULT/'upstream-tests.xml')]
with (RESULT/'upstream-tests.log').open('w') as log:
 result=subprocess.run(args,env=env,stdout=log,stderr=subprocess.STDOUT)
print('\n'.join((RESULT/'upstream-tests.log').read_text().splitlines()[-25:]))
sys.exit(result.returncode)
