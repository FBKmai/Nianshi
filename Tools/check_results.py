from pathlib import Path
import sys, json
p=Path(sys.argv[1]); shots=[]
for report, folder in [('summary.json','Screens'), ('wide-summary.json','WideScreens')]:
    stats=json.loads((p/report).read_text('utf8'))
    assert stats['result']=='Passed' and stats['failedTests']==0 and stats['skippedTests']==0, stats.get('testFailures')
    assert stats['passedTests'] >= (60 if report=='summary.json' else 1)
    for test in json.loads((p/folder/'manifest.json').read_text('utf8')):
        for a in test['attachments']:
            name=a['suggestedHumanReadableName'].split('_')[0]
            if not name[:2].isdigit():continue
            assert (p/folder/a['exportedFileName']).stat().st_size>10000, name
            shots.append(name[:2])
print('Captured screens:',sorted(shots))
assert all(f'{i:02d}' in shots for i in range(1,36)),shots
