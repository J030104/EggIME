#!/usr/bin/env python3
import argparse, json, os, pathlib, plistlib, shutil, subprocess, tempfile, time
P=pathlib.Path
ap=argparse.ArgumentParser();ap.add_argument('installer',type=P);ap.add_argument('--red',action='store_true');args=ap.parse_args()
installer=args.installer.resolve()
root=P(tempfile.mkdtemp(prefix='eggime-installer-acceptance-',dir='/private/tmp'))
results={}
def command(argv,**kw):return subprocess.run([str(x) for x in argv],capture_output=True,text=True,**kw)
c=root/'main.c';c.write_text('#include <stdio.h>\n#include <stdlib.h>\n#include <string.h>\n#include <unistd.h>\nint main(int n,char **v){if(n>1&&!strcmp(v[1],"--hold")){sleep(60);return 0;} if(n>1&&!strcmp(v[1],"--register")){char *p=getenv("EGGIME_TEST_REGISTRATION_MARKER");if(p){FILE *f=fopen(p,"w");if(f){fputs("registered",f);fclose(f);}}}return 0;}\n')
binary=root/'fixture-executable'
build=command(['/usr/bin/clang',c,'-o',binary],env={**os.environ,'CLANG_MODULE_CACHE_PATH':str(root/'clang-cache')});assert build.returncode==0,build.stderr

def app(path,version='1.0',identity='local.eggime.inputmethod.EggIME'):
 (path/'Contents/MacOS').mkdir(parents=True)
 shutil.copy2(binary,path/'Contents/MacOS/EggIME')
 info={'CFBundleIdentifier':identity,'CFBundleExecutable':'EggIME','CFBundlePackageType':'APPL','CFBundleShortVersionString':version,'CFBundleVersion':'1'}
 (path/'Contents/Info.plist').write_bytes(plistlib.dumps(info))
 r=command(['/usr/bin/codesign','--force','--sign','-','--timestamp=none',path]);assert r.returncode==0,r.stderr
 return path

def fixture(name):
 d=root/name;pkg=d/'package with spaces';pkg.mkdir(parents=True)
 shutil.copy2(installer,pkg/'install.command')
 source=app(pkg/'EggIME.app');stage=d/'isolated Library';marker=d/'registered'
 env={**os.environ,'EGGIME_INSTALL_STAGING_ROOT':str(stage),'EGGIME_TEST_REGISTRATION_MARKER':str(marker)}
 env.pop('SUDO_USER',None)
 return d,pkg,source,stage,marker,env

def invoke(pkg,env,*flags):return command(['/bin/bash',pkg/'install.command',*flags],cwd='/private/tmp',env=env)
def version(path):return plistlib.loads((path/'Contents/Info.plist').read_bytes())['CFBundleShortVersionString']
def test(name,fn):
 try:fn();results[name]={'passed':True}
 except Exception as e:results[name]={'passed':False,'error':str(e)}

def package():
 d,pkg,src,stage,marker,env=fixture('package')
 r=invoke(pkg,env)
 assert r.returncode==0,{'exit':r.returncode,'stdout':r.stdout,'stderr':r.stderr}
 assert version(stage/'Input Methods/EggIME.app')=='1.0'
 assert not marker.exists(),'staging must not register a source'
 assert not (pkg/'build-app.sh').exists()
test('packaged_default_installs_without_build_script',package)
if not args.red:
 def check():
  d,pkg,src,stage,marker,env=fixture('check');r=invoke(pkg,env,'--check')
  assert r.returncode==0,(r.stdout,r.stderr)
  assert not stage.exists() and not marker.exists()
 test('check_only_does_not_install_or_register',check)
 def missing():
  d,pkg,src,stage,marker,env=fixture('missing');shutil.rmtree(src);r=invoke(pkg,env)
  assert r.returncode!=0 and 'build-app.sh' not in r.stderr+r.stdout,(r.stdout,r.stderr)
  assert not stage.exists()
 test('missing_packaged_app_never_falls_back_to_build',missing)
 def invalid():
  d,pkg,src,stage,marker,env=fixture('invalid');shutil.rmtree(src);app(src,identity='another.application');r=invoke(pkg,env,'--check')
  assert r.returncode!=0 and not stage.exists()
 test('wrong_identity_is_rejected',invalid)
 def signature():
  d,pkg,src,stage,marker,env=fixture('signature');p=src/'Contents/MacOS/EggIME';p.write_bytes(p.read_bytes()+b'changed');r=invoke(pkg,env,'--check')
  assert r.returncode!=0 and not stage.exists()
 test('tampered_signature_is_rejected',signature)
 def missing_version():
  d,pkg,src,stage,marker,env=fixture('version');info=plistlib.loads((src/'Contents/Info.plist').read_bytes());info.pop('CFBundleShortVersionString');(src/'Contents/Info.plist').write_bytes(plistlib.dumps(info));r=command(['/usr/bin/codesign','--force','--sign','-','--timestamp=none',src]);assert r.returncode==0;r=invoke(pkg,env,'--check')
  assert r.returncode!=0 and not stage.exists()
 test('missing_version_is_rejected',missing_version)
 def update():
  d,pkg,src,stage,marker,env=fixture('backup');target=app(stage/'Input Methods/EggIME.app',version='0.9');r=invoke(pkg,env)
  assert r.returncode==0,(r.stdout,r.stderr)
  assert version(target)=='1.0'
  backups=list((stage/'Application Support/EggIME/Install Backups').glob('*.app'));assert len(backups)==1 and version(backups[0])=='0.9'
  assert not marker.exists()
 test('update_preserves_old_version_in_backup',update)
 def old_other():
  d,pkg,src,stage,marker,env=fixture('other');target=app(stage/'Input Methods/EggIME.app',version='0.9',identity='another.application');r=invoke(pkg,env)
  assert r.returncode!=0 and version(target)=='0.9'
 test('unrelated_existing_app_is_preserved',old_other)
 def copy_failure():
  d,pkg,src,stage,marker,env=fixture('copy');target=app(stage/'Input Methods/EggIME.app',version='0.9');tools=d/'bin';tools.mkdir();shim=tools/'ditto';shim.write_text('#!/bin/bash\nexit 81\n');shim.chmod(0o755);env['PATH']=str(tools)+':'+env['PATH'];r=invoke(pkg,env)
  assert r.returncode!=0 and version(target)=='0.9'
  assert not list((stage/'Input Methods').glob('.EggIME-install.*'))
 test('copy_failure_preserves_existing_app',copy_failure)
 def promotion_failure():
  d,pkg,src,stage,marker,env=fixture('promotion');target=app(stage/'Input Methods/EggIME.app',version='0.9');tools=d/'bin';tools.mkdir();shim=tools/'mv';shim.write_text('#!/bin/bash\nif [[ "$1" == *"/.EggIME-install."* && "$2" == *"/Input Methods/EggIME.app" ]]; then exit 82; fi\nexec /bin/mv "$@"\n');shim.chmod(0o755);env['PATH']=str(tools)+':'+env['PATH'];r=invoke(pkg,env)
  assert r.returncode!=0 and version(target)=='0.9',(r.stdout,r.stderr)
  assert not list((stage/'Input Methods').glob('.EggIME-install.*'))
 test('promotion_failure_restores_backup',promotion_failure)
 def dev():
  d,pkg,src,stage,marker,env=fixture('dev');scripts=d/'project/Scripts';scripts.mkdir(parents=True);shutil.copy2(installer,scripts/'install.sh');receipt=d/'build-called';b=scripts/'build-app.sh';b.write_text('#!/bin/bash\nset -e\nmkdir -p "'+str(d/'project/Build')+'"\nditto "'+str(src)+'" "'+str(d/'project/Build/EggIME.app')+'"\ntouch "'+str(receipt)+'"\n');b.chmod(0o755)
  r=command(['/bin/bash',scripts/'install.sh'],env=env,cwd='/private/tmp');assert r.returncode==0,(r.stdout,r.stderr)
  assert receipt.exists() and version(stage/'Input Methods/EggIME.app')=='1.0'
  receipt.unlink();r=command(['/bin/bash',scripts/'install.sh','--skip-build'],env=env);assert r.returncode==0 and not receipt.exists()
 test('development_build_and_skip_build_remain_available',dev)
 def active():
  d,pkg,src,stage,marker,env=fixture('active');env.pop('EGGIME_INSTALL_STAGING_ROOT');child=subprocess.Popen([str(src/'Contents/MacOS/EggIME'),'--hold'])
  try:
   tools=d/'bin';tools.mkdir();blocked=d/'mkdir-was-attempted';shim=tools/'mkdir';shim.write_text('#!/bin/bash\ntouch "'+str(blocked)+'"\nexit 83\n');shim.chmod(0o755);env['PATH']=str(tools)+':'+env['PATH']
   seen=False
   for _ in range(50):
    if str(child.pid) in command(['/usr/bin/pgrep','-x','EggIME']).stdout.split():seen=True;break
    time.sleep(.02)
   assert seen,'Process inspection unavailable; refuse to invoke the live-path test'
   r=invoke(pkg,env);assert r.returncode==2,(r.stdout,r.stderr)
   assert not marker.exists() and not blocked.exists()
  finally:child.terminate();child.wait()
 test('running_input_method_is_refused_before_install',active)
 def staging_symlinks():
  for component in ['Input Methods','Application Support']:
   d,pkg,src,stage,marker,env=fixture('symlink-'+component.replace(' ',''));stage.mkdir();outside=d/'external Library';outside.mkdir();(stage/component).symlink_to(outside,target_is_directory=True)
   r=invoke(pkg,env);assert r.returncode!=0,(r.stdout,r.stderr)
   assert not list(outside.iterdir()) and not marker.exists()
 test('staging_destination_symlinks_are_rejected',staging_symlinks)

passed=all(x['passed'] for x in results.values());print(json.dumps({'passed':passed,'tests':results,'count':len(results),'testRoot':str(root),'realUserHomeChanged':False,'realInputSourceRegistered':False},ensure_ascii=False,indent=2));raise SystemExit(0 if passed else 1)
