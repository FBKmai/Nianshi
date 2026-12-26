import json
import re
import subprocess
import sys

available = json.loads(subprocess.check_output(['xcrun','simctl','list','devices','available','-j']))['devices']
choices = []
for runtime, devices in available.items():
    if '.iOS-' not in runtime:
        continue
    version = tuple(map(int, re.findall(r'\d+', runtime.split('iOS-')[-1])[:2]))
    for device in devices:
        if not device['name'].startswith('iPhone'):
            continue
        choices.append(('Duo' in device['name'], version, device['name'], device['udid']))
if not choices:
    sys.exit('No iPhone runtime installed')
_, version, name, udid = max(choices)
print('Testing:', name, version, file=sys.stderr)
print(udid)

