import {createClient} from '@supabase/supabase-js'

import {setupEmail} from './email.js'
const url=import.meta.env.VITE_SUPABASE_URL
const key=import.meta.env.VITE_SUPABASE_PUBLISHABLE_KEY
export const client=url&&key?createClient(url,key,{auth:{flowType:'pkce'}}):null
const auth=client?.auth
const info=document.getElementById('authInfo')

export async function enter(open){
  if(auth)setupEmail(document.getElementById('signin'),auth)
  const guest=()=>{localStorage.setItem('sw.guest','yes');open()}
  document.getElementById('guest').onclick=guest
  for(const provider of ['apple','google']){
    document.getElementById(provider).onclick=async()=>{
      if(!auth){
        info.textContent='Sign-in is not configured for this build. Continue as guest to track sessions locally.'
        return
      }
      localStorage.removeItem('sw.guest')
      try{
        const {error}=await auth.signInWithOAuth({provider,options:{redirectTo:location.origin+'/'}})
        if(error)throw error
      }catch{info.textContent='Sign-in could not start. Retry or continue as guest.'}
    }
  }
  if(auth){
    try{
      const {data:{session},error}=await auth.getSession()
      if(error)throw error
      if(session){
        const {data:{user},error:invalid}=await auth.getUser()
        if(invalid||!user)throw invalid
        localStorage.removeItem('sw.guest')
        auth.onAuthStateChange((event,current)=>{
          if(event==='SIGNED_OUT'||(current&&current.user.id!==user.id))location.replace('/')
        })
        return open(user.id)
      }
      if(location.search.includes('error')||location.hash.includes('error'))info.textContent='Sign-in was canceled or unsuccessful.'
    }catch{info.textContent='Unable to restore your account. Please sign in again.'}
  }else info.textContent='Local preview · Provider sign-in needs configuration.'
  if(localStorage.getItem('sw.guest'))return guest()
  document.getElementById('signin').hidden=false
}

export async function leave(){
  localStorage.removeItem('sw.guest')
  if(auth)await auth.signOut({scope:'local'})
  location.replace('/')
}
