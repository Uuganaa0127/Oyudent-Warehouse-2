// Bounded one-shot helper. The native Flutter screen controls every action.
import {find,inspect} from './reader.mjs';
import {language} from './translations.mjs';
try {
  let input='';
  process.stdin.setEncoding('utf8');
  for await (const chunk of process.stdin) {
    input+=chunk;
    if (input.length>40000000) throw Error('Input too long.');
  }
  const request=JSON.parse(input);
  const result=request.action==='find'?await find(request):
    request.action==='inspect'?await inspect(request):await language(request);
  process.stdout.write(JSON.stringify(result));
} catch (e) {
  process.stdout.write(JSON.stringify({error:String(e.message).slice(0,260)}));
}
