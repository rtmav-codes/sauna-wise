// Own the PKCE exchange so a failed callback cannot silently open an older account.
function takeCallback(){
  const page=new URL(location.href)
  const query=page.searchParams
  const hash=new URLSearchParams(page.hash.slice(1))
  const has=name=>query.has(name)||hash.has(name)
  const rejected=['error','error_code','error_description','error_uri','access_token','refresh_token',
    'provider_token','provider_refresh_token','id_token','token_type','expires_in','expires_at']
  const failed=rejected.some(has)
  if(!failed&&!has('code')&&!has('sb_flow_id')){
    // A reload after a failed exchange must not silently resume an old guest
    // or another account. This history entry remembers no code or token.
    return history.state?.swCallback ? {code:null} : null
  }
  const codes=query.getAll('code')
  const flows=query.getAll('sb_flow_id')
  const valid=!failed&&!hash.has('code')&&!hash.has('sb_flow_id')&&
    codes.length===1&&/^\S+$/.test(codes[0])&&flows.length<=1
  for(const field of ['code','state','sb_flow_id',...rejected]){
    query.delete(field)
  }
  page.hash=''
  history.replaceState({...history.state,swCallback:true},'',page)
  return {code:valid?codes[0]:null,flowId:flows[0]}
}

// Clear callback parameters before the SDK initializes or the splash plays.
export const callback=takeCallback()

export function clearCallback(){
  if(!history.state?.swCallback)return
  const {swCallback,...rest}=history.state
  history.replaceState(rest,'')
}
