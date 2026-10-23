#!/usr/bin/env python3
"""Summarize a settings journal without camera imagery or device identifiers."""
import json
import sys

def ranges(values):
    values = sorted(set(values))
    result = []
    for value in values:
        if result and value == result[-1][1] + 1:
            result[-1][1] = value
        else:
            result.append([value, value])
    return result

source = json.load(open(sys.argv[1]))
results = []
for item in source['results']:
    trials = item['trials']
    accepted = [t['requested'] for t in trials if not t.get('error') and t.get('actual') == t['requested']]
    rejected = [t['requested'] for t in trials if t.get('error')]
    mismatches = [t for t in trials if not t.get('error') and t.get('actual') != t['requested']]
    result = dict(name=item['name'], original=item.get('original'), tested_ranges=ranges(t['requested'] for t in trials),
                  accepted_ranges=ranges(accepted), rejected_ranges=ranges(rejected), readback_mismatches=mismatches,
                  original_restored=item['restored'], error=item.get('error'))
    results.append(result)
    print(item['name'], 'tested', len(trials), 'accepted', result['accepted_ranges'], 'rejected', result['rejected_ranges'],
          'restored', item['restored'], item.get('error') or '')
print('Complete:', source['complete'], 'Trials:', sum(len(x['trials']) for x in source['results']))
if len(sys.argv) > 2:
    assert source['complete'], 'Refusing to publish an incomplete audit as validation'
    with open(sys.argv[2], 'w') as output:
        json.dump(dict(scope='User P2 Pro; runtime acceptance and readback, not independent physical effect/accuracy validation',
                       complete=True, results=results), output, indent=2)
        output.write('\n')
