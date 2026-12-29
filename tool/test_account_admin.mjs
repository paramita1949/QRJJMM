import assert from 'node:assert/strict';
import {pathToFileURL} from 'node:url';
let handler;
let email='other@example.test';
let role='admin';
let mutations=0;
globalThis.Deno={env:{get:()=> 'fixture'},serve:(h)=>{handler=h;}};
globalThis.fetch=async (url,init) => {
  if(url.endsWith('/auth/v1/user')) return Response.json({email,app_metadata:{app_role:role}});
  mutations++;
  return Response.json({users:[]});
};
await import(process.argv[2] ? pathToFileURL(process.argv[2]).href : new URL('./qrscan-account-admin/index.ts',import.meta.url).href);
async function request(action='create') {
  return await handler(new Request('https://fixture/account',{method:'POST',headers:{authorization:'Bearer fixture'},body:JSON.stringify({action,email:'new@example.test',password:'Custom-123',role:'viewer'})}));
}
assert.equal((await request()).status,403,'other upload admins must not create users');
assert.equal((await request('list')).status,403);
assert.equal((await request('updatePassword')).status,403);
assert.equal((await request('delete')).status,403);
assert.equal(mutations,0);
email=' ADMIN@JIEMEI.COM ';
assert.equal((await request()).status,200,'root admin can create users');
assert.equal(mutations,1);
role='viewer';
assert.equal((await request()).status,403);
console.log('ACCOUNT_ADMIN: other-admin create/list/update/delete=403; root-admin create=200; non-admin=403; no unauthorized mutations');
