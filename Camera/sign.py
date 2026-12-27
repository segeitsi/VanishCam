"""Sign a separate copy for local development with Apple-issued profiles."""
import plistlib, subprocess, sys, shutil, tempfile
from pathlib import Path
if len(sys.argv)!=6:
    sys.exit('python3 sign.py VanishCam.app NEW_FOLDER SIGNING_IDENTITY HOST.provisionprofile CAMERA.provisionprofile')
_,src,folder,identity,hp,cp=sys.argv
app=Path(folder)/'VanishCam.app'
host='local.oshi.VanishCam'
ext=host+'.Camera'
def read(path,identifier):
    profile=plistlib.loads(subprocess.check_output(['security','cms','-D','-i',path]))
    team=profile['TeamIdentifier'][0]
    ent=profile['Entitlements']
    if ent.get('com.apple.application-identifier')!=team+'.'+identifier:
        sys.exit('Профиль не соответствует '+identifier)
    return team
team=read(hp,host)
if read(cp,ext)!=team:sys.exit('Разные команды разработчиков')
if not identity or identity=='-':sys.exit('Нужна подпись разработчика Apple')
shutil.copytree(src,app,symlinks=True)
sx=app/'Contents/Library/SystemExtensions'/(ext+'.systemextension')
p=sx/'Contents/Info.plist'
info=plistlib.loads(p.read_bytes())
info['CMIOExtension']['CMIOExtensionMachServiceName']=team+'.'+ext
p.write_bytes(plistlib.dumps(info))
def sign(path,*extra):
    subprocess.run(['codesign','--force','--sign',identity,'--options','runtime',*extra,path],check=True)
for path in app.rglob('*'):
    if path.suffix in ('.so','.dylib') and path.is_file():sign(path)
for target,identifier,profile in [(sx,ext,cp),(app,host,hp)]:
    shutil.copyfile(profile,target/'Contents/embedded.provisionprofile')
    ent={'com.apple.application-identifier':team+'.'+identifier,'com.apple.developer.team-identifier':team,
         'com.apple.security.app-sandbox':True,'com.apple.security.application-groups':[team+'.'+host]}
    if target==app:
        ent.update({'com.apple.developer.system-extension.install':True,'com.apple.security.device.camera':True,
                    'com.apple.security.device.audio-input':True})
    with tempfile.NamedTemporaryFile() as f:
        f.write(plistlib.dumps(ent));f.flush()
        sign(target,'--entitlements',f.name)
subprocess.run(['codesign','--verify','--strict','--deep',app],check=True)
