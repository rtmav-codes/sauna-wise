import {createClient} from '@supabase/supabase-js'
import {setupEmail} from './email.js'

const url=import.meta.env.VITE_SUPABASE_URL?.trim()
const key=import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY?.trim()

function configuredClient(){
  if(!url||!/^sb_publishable_[\w-]+$/.test(key)||!window.isSecureContext)return null
  try{
    const project=new URL(url)
    const local=project.protocol==='http:'&&['localhost','127.0.0.1','[::1]'].includes(project.hostname)
    if((project.protocol!=='https:'&&!local)||project.href!==project.origin+'/')return null
    return createClient(project.origin,key,{auth:{flowType:'pkce',detectSessionInUrl:false}})
  }catch{return null}
}

export const client=configuredClient()
const auth=client?.auth
const info=document.getElementById('authInfo')
let leaving=false

// Own the PKCE exchange so a failed callback cannot silently open an older account.
function takeCallback(){
  const page=new URL(location.href)
  const query=page.searchParams
  const hash=new URLSearchParams(page.hash.slice(1))
  const has=name=>query.has(name)||hash.has(name)
  const failed=['error','error_code','error_description','access_token','refresh_token'].some(has)
  if(!failed&&!has('code'))return null
  const codes=query.getAll('code')
  const valid=!failed&&!hash.has('code')&&codes.length===1&&codes[0].trim()
  for(const field of ['code','error','error_code','error_description','state','sb_flow_id',
    'access_token','refresh_token','provider_token','provider_refresh_token','expires_in','expires_at','token_type']){
    query.delete(field)
  }
  page.hash=''
  history.replaceState(history.state,'',page)
  return {code:valid?codes[0]:null}
}

const callback=takeCallback()
// Going Back from a provider can restore a frozen page with disabled buttons.
window.addEventListener('pageshow',event=>{if(event.persisted)location.reload()})

export async function enter(open){
  const signin=document.getElementById('signin')
  const setBusy=busy=>{
    for(const field of signin.querySelectorAll('input,button'))field.disabled=busy
  }
  const providers=['apple','google']
  if(!callback&&localStorage.getItem('sw.guest')==='yes')return open()
  if(!auth){
    info.textContent='Local preview · Sign-in is not configured. Guest sessions stay in this browser.'
  }else if(callback&&!callback.code){
    info.textContent='Sign-in was canceled or unsuccessful. Try again or continue as guest.'
  }else{
    try{
      const {data:{session},error}=callback
        ?await auth.exchangeCodeForSession(callback.code)
        :await auth.getSession()
      if(error||(callback&&!session))throw error
      if(session){
        const {data:{user},error:invalid}=await auth.getUser()
        if(invalid||!user?.id||user.id!==session.user?.id)throw invalid
        localStorage.removeItem('sw.guest')
        auth.onAuthStateChange((event,current)=>{
          if(!leaving&&(event==='SIGNED_OUT'||current?.user?.id!==user.id))location.replace('/')
        })
        // If loading the journal fails, the app exposes a sign-out and retry button.
        for(const provider of providers)document.getElementById(provider).hidden=true
        return open(user.id)
      }
    }catch{
      info.textContent=callback?'Sign-in could not finish. Try again in the browser where you started.':
        'Unable to restore your account. Check your connection or sign in again.'
    }
  }

  if(auth)setupEmail(signin,auth,setBusy)
  document.getElementById('guest').onclick=()=>{
    signin.querySelector('form')?.reset()
    localStorage.setItem('sw.guest','yes')
    return open()
  }
  for(const provider of providers){
    const button=document.getElementById(provider)
    button.onclick=async()=>{
      if(!auth||button.disabled)return
      setBusy(true)
      const name=provider==='apple'?'Apple':'Google'
      info.textContent='Connecting to '+name+'…'
      try{
        // The SDK builds the redirect locally, even for disabled providers.
        const response=await fetch(new URL('/auth/v1/settings',url),{
          headers:{apikey:key},signal:AbortSignal.timeout(10000),cache:'no-store'
        })
        if(!response.ok)throw new Error()
        const {external}=await response.json()
        if(external?.[provider]!==true){
          info.textContent=name+' sign-in is not enabled. Try another option or continue as guest.'
          setBusy(false)
          return
        }
        signin.querySelector('form')?.reset()
        const {error}=await auth.signInWithOAuth({provider,options:{redirectTo:location.origin+'/'}})
        if(error)throw error
      }catch{
        info.textContent='Sign-in could not start. Check your connection or continue as guest.'
        setBusy(false)
      }
    }
  }
  signin.hidden=false
}

export async function leave(){
  if(leaving)return
  leaving=true
  try{
    localStorage.removeItem('sw.guest')
    if(auth){
      // SIGNED_OUT can fire before the server has received the logout request.
      const {error}=await auth.signOut({scope:'local'})
      if(error){
        const result=await auth.getSession()
        if(result.error||result.data.session)throw error
        alert('Signed out in this browser. Server sign-out could not be confirmed.')
      }
    }
    location.replace('/')
  }catch{
    leaving=false
    alert('Could not sign out. Please retry before leaving this browser.')
  }
}
