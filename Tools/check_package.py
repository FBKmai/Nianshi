from zipfile import ZipFile
from pathlib import Path
import sys, plistlib, json
ipa = ZipFile(sys.argv[1]); assert ipa.testzip() is None
main = 'Payload/Nianshi.app/'
groups = set()
versions = set()
for path, name in [(main, '念时'), (main+'PlugIns/NianshiWidget.appex/', '念时速记')]:
    info = plistlib.loads(ipa.read(path+'Info.plist'))
    assert info['CFBundleDisplayName'] == name
    versions.add(info['CFBundleVersion'])
    code = ipa.read(path+info['CFBundleExecutable'])
    assert len(code)>100000 and b'ScenarioTransport' not in code
    group = info['NianshiAppGroupID']
    assert group.startswith('group.') and '$' not in group
    groups.add(group)
    metadata = json.loads(ipa.read(path+'Metadata.appintents/extract.actionsdata'))
    actions = metadata['actions']
    recording_actions = {'DirectWidgetVoiceIntent', 'WidgetVoiceIntent', 'FinishWidgetRecordingIntent'}
    required = {'QuickCaptureIntent'} | recording_actions
    assert required.issubset(actions), (path, required.difference(actions))
    # The Control Center OpenIntent remains separate. All recording actions
    # must be background-only in the compiled metadata, not just the source.
    assert not actions['DirectWidgetVoiceIntent'].get('parameters'), 'direct tap must have no parameters'
    for action in recording_actions:
        intent = actions[action]
        assert intent['openAppWhenRun'] is False and intent['supportedModes'] == 1, (path, action, 'not background-only')
        protocols = intent['systemProtocols']
        assert 'com.apple.link.systemProtocol.AudioRecording' in protocols, (path, action)
        assert 'com.apple.link.systemProtocol.SessionStarting' in protocols, (path, action, 'missing LiveActivityIntent')
        if 'allowedTargets' in intent:
            assert intent['allowedTargets'] == [{'type': 1}], (path, action, 'expected main app')
        assert 'com.apple.link.systemProtocol.ForegroundContinuable' not in protocols, (path, action)
    if path == main:
        assert 'CFBundleIcons' in info
        assert info['NSSupportsLiveActivities'] is True and 'audio' in info['UIBackgroundModes']
        assert all('NS'+p+'UsageDescription' in info for p in ['CalendarsFullAccess','CalendarsWriteOnlyAccess','Microphone','SpeechRecognition'])
    else:
        assert b'Nianshi.DirectCapture' in code and b'Nianshi.QuickCapture' in code
        appearance = actions['CaptureAppearanceIntent']
        assert 'com.apple.link.systemProtocol.WidgetConfiguration' in appearance['systemProtocols']
        assert {p['name'] for p in appearance['parameters']} == {'assistant', 'style'}
        enums = {e['identifier']: {c['identifier'] for c in e['cases']} for e in metadata['enums']}
        assert enums['CaptureAssistant'] == {'Bridget', 'Alf', 'Wanzhou'}
        assert enums['CaptureStyle'] == {'street', 'paper'}
        assert path+'Assets.car' in ipa.namelist()
    print(info['CFBundleIdentifier'],info['DTSDKName'],len(code))
assert len(groups) == 1, 'App and widget group identifiers disagree'
assert len(versions) == 1, 'App and widget build numbers disagree'
assert not any(i.endswith(('Scenario.json','.p12','.mobileprovision','.swift')) for i in ipa.namelist())
