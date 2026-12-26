from zipfile import ZipFile
from pathlib import Path
import sys, plistlib
ipa = ZipFile(sys.argv[1]); assert ipa.testzip() is None
main = 'Payload/Nianshi.app/'
for path, name in [(main, '念时'), (main+'PlugIns/NianshiWidget.appex/', '念时速记')]:
    info = plistlib.loads(ipa.read(path+'Info.plist'))
    assert info['CFBundleDisplayName'] == name
    code = ipa.read(path+info['CFBundleExecutable'])
    assert len(code)>100000 and b'ScenarioTransport' not in code
    assert path+'Metadata.appintents/extract.actionsdata' in ipa.namelist()
    if path == main:
        assert 'CFBundleIcons' in info
        assert all('NS'+p+'UsageDescription' in info for p in ['CalendarsFullAccess','CalendarsWriteOnlyAccess','Microphone','SpeechRecognition'])
    print(info['CFBundleIdentifier'],info['DTSDKName'],len(code))
assert not any(i.endswith(('Scenario.json','.p12','.mobileprovision','.swift')) for i in ipa.namelist())
