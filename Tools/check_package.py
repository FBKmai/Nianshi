from zipfile import ZipFile
import sys, plistlib, json, re, struct

MIN_SDK = (27, 3, 0)  # Duo layout and the matching hinge-test SDK


def arm64_ios_sdk(code, path):
    assert len(code) >= 32, (path, 'truncated Mach-O header')
    magic, cpu, _, _, ncmds, sizeofcmds = struct.unpack_from('<6I', code)
    # Device builds are thin little-endian Mach-O 64 (CPU_TYPE_ARM64).
    assert (magic, cpu) == (0xfeedfacf, 0x0100000c), (path, 'expected arm64 Mach-O')
    offset, end = 32, 32 + sizeofcmds
    assert end <= len(code), (path, 'truncated Mach-O load commands')
    sdk = None
    for _ in range(ncmds):
        assert offset + 8 <= end, (path, 'truncated Mach-O load command')
        cmd, size = struct.unpack_from('<2I', code, offset)
        assert 8 <= size <= end - offset and size % 8 == 0, (path, 'invalid Mach-O load command size')
        if cmd == 0x32:  # LC_BUILD_VERSION
            assert sdk is None and size >= 24, (path, 'invalid LC_BUILD_VERSION')
            platform, _, sdk, ntools = struct.unpack_from('<4I', code, offset + 8)
            assert platform == 2 and size == 24 + 8 * ntools, (path, 'expected device iOS LC_BUILD_VERSION')
        offset += size
    assert offset == end and sdk is not None, (path, 'missing or invalid LC_BUILD_VERSION')
    return sdk >> 16, (sdk >> 8) & 0xff, sdk & 0xff


if not __debug__:
    sys.exit('Package checks require assertions; run Python without optimization.')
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
    sdk_name = info.get('DTSDKName', '')
    sdk_match = re.fullmatch(r'iphoneos([0-9]+)(?:\.([0-9]+))?(?:\.([0-9]+))?', sdk_name)
    assert sdk_match and tuple(map(int, sdk_match.groups('0'))) >= MIN_SDK, (path, 'DTSDKName', sdk_name, f'expected iOS SDK >= {MIN_SDK}')
    sdk = arm64_ios_sdk(code, path)
    sdk_version = '.'.join(map(str, sdk))
    assert sdk >= MIN_SDK and sdk == tuple(map(int, sdk_match.groups('0'))), (path, 'LC_BUILD_VERSION SDK', sdk_version, f'expected iOS SDK >= {MIN_SDK}')
    group = info['NianshiAppGroupID']
    assert group.startswith('group.') and '$' not in group
    groups.add(group)
    metadata = json.loads(ipa.read(path+'Metadata.appintents/extract.actionsdata'))
    actions = metadata['actions']
    recording_actions = {
        'DirectWidgetVoiceIntent',
        'StopWidgetRecordingIntent',
        'WidgetVoiceIntent',
        'FinishWidgetRecordingIntent',
    }
    required = {'QuickCaptureIntent', 'SwitchWidgetFeedTabIntent'} | recording_actions
    assert required.issubset(actions), (path, required.difference(actions))
    # Pure widget UI tab switcher runs in background without audio/live-activity protocols.
    switch_intent = actions['SwitchWidgetFeedTabIntent']
    assert switch_intent['openAppWhenRun'] is False and switch_intent['supportedModes'] == 1, (
        path, 'SwitchWidgetFeedTabIntent', 'not background-only'
    )
    assert 'com.apple.link.systemProtocol.ForegroundContinuable' not in switch_intent.get('systemProtocols', []), (
        path, 'SwitchWidgetFeedTabIntent'
    )
    for param in switch_intent.get('parameters', []):
        has_default = 'LNValueTypeSpecificMetadataKeyDefaultValue' in param.get('typeSpecificMetadata', [])
        assert param.get('isOptional') or has_default, (
            path, 'SwitchWidgetFeedTabIntent', param.get('name'), 'tab-switch parameter must be optional or have a default'
        )
    # The Control Center OpenIntent remains separate. All recording actions
    # must be background-only in the compiled metadata, not just the source.
    for action in ('DirectWidgetVoiceIntent', 'StopWidgetRecordingIntent'):
        assert not actions[action].get('parameters'), (path, action, 'Home Screen direct/stop tap must have no parameters')
    for action in ('DirectWidgetVoiceIntent', 'StopWidgetRecordingIntent', 'WidgetVoiceIntent'):
        intent = actions[action]
        assert intent.get('authenticationPolicy') == 1 and intent.get('isAuthPolExplicit') is True, (
            path, action, 'expected explicit requiresAuthentication policy'
        )
    for action in recording_actions:
        intent = actions[action]
        assert intent['openAppWhenRun'] is False and intent['supportedModes'] == 1, (path, action, 'not background-only')
        protocols = intent['systemProtocols']
        assert 'com.apple.link.systemProtocol.AudioRecording' in protocols, (path, action)
        assert 'com.apple.link.systemProtocol.SessionStarting' in protocols, (path, action, 'missing LiveActivityIntent')
        assert intent.get('allowedTargets') == [{'type': 1}], (path, action, 'expected allowedTargets to be .main only')
        assert 'com.apple.link.systemProtocol.ForegroundContinuable' not in protocols, (path, action)
        for param in intent.get('parameters', []):
            has_default = 'LNValueTypeSpecificMetadataKeyDefaultValue' in param.get('typeSpecificMetadata', [])
            assert param.get('isOptional') or has_default, (
                path, action, param.get('name'), 'recording intent parameter must be optional or have a default'
            )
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
        posters = {f'{i:02d}' for i in range(1, 19) if i not in (1, 2, 6)}
        cities = {'01B', '02B', '03B', '06B', '13B', '14B'}
        assert enums['CaptureAssistant'] == posters | cities | {'Bridget', 'Alf', 'Wanzhou'}
        assert enums['CaptureStyle'] == {'street', 'paper'}
        assert enums['WidgetFeedTab'] == {'todo', 'idea'}
        assert path+'Assets.car' in ipa.namelist()
    print(info['CFBundleIdentifier'], sdk_name, f'arm64 iOS SDK {sdk_version}', len(code))
assert len(groups) == 1, 'App and widget group identifiers disagree'
assert len(versions) == 1, 'App and widget build numbers disagree'
assert not any(i.endswith(('Scenario.json','.p12','.mobileprovision','.swift')) for i in ipa.namelist())
