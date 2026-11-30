from pathlib import Path
import sys,json,datetime,shutil
root=Path(__file__).resolve().parents[2];v=root/'Verification'
phase,first,last=sys.argv[1],int(sys.argv[2]),int(sys.argv[3]);stem={'50':'acceptance-50','8':'heldout-8'}[phase]
plan=json.loads((v/(stem+'-physical-replay-plan.json')).read_text());ledgerpath=v/(stem+'-native-final.json')
ledger=json.loads(ledgerpath.read_text());raw=(v/'EggIME-50-native.txt').read_text();rawlines=raw.splitlines();actual=[x for x in rawlines if x!=''];expected=[x['expected'] for x in plan['fixtures'] if x['id']<=last]
report=json.loads(Path('/private/tmp/eggime-key-replay-report.json').read_text());assert report.get('firstID')==first and report.get('lastID')==last,report
assert report.get('backspaces')==0 and report.get('deletes')==0,report
prefix=stem+f'-native-{first:02d}-{last:02d}';(v/(prefix+'.txt')).write_text(raw);(v/(prefix+'-tool.json')).write_text(json.dumps(report,ensure_ascii=False,indent=2)+'\n')
errors=[{'id':i+1,'expected':e,'observed':actual[i] if i<len(actual) else None} for i,e in enumerate(expected) if i>=len(actual) or actual[i]!=e]
if len(actual)>len(expected):errors.append({'unexpectedExtraLines':actual[len(expected):]})
batch={'firstID':first,'lastID':last,'recordedUTC':datetime.datetime.now(datetime.timezone.utc).isoformat(),'cumulativeExpectedLines':len(expected),'rawLineCount':len(rawlines),'emptyDriverSeparators':len(rawlines)-len(actual),'whitespaceTrimmed':False,'exact':not errors,'errors':errors,'raw':prefix+'.txt','tool':prefix+'-tool.json'}
ledger['batches'].append(batch);ledger['passed']=len(expected) if not errors else sum(i<len(actual) and actual[i]==e for i,e in enumerate(expected));ledger['complete']=last==len(plan['fixtures']) and not errors;ledger['lastAttemptExact']=not errors;ledgerpath.write_text(json.dumps(ledger,ensure_ascii=False,indent=2)+'\n');print(json.dumps(batch,ensure_ascii=False));raise SystemExit(0 if not errors else 1)
