export function setupEmail(container,auth,setBusy){
  if(!container || container.querySelector('[data-email-auth]'))return

  const panel=document.createElement('details')
  panel.dataset.emailAuth=''
  panel.innerHTML=`
    <summary style="cursor:pointer;background:#25262b;border-radius:30px;padding:16px;font-size:14px;font-weight:600">Continue with email</summary>
    <form method="post" style="text-align:left">
      <label style="display:block;margin:12px 0">Email
        <input type="email" name="email" required autocomplete="username" autocapitalize="none" spellcheck="false" style="width:100%;font-size:16px">
      </label>
      <label>Password
        <input type="password" name="password" required autocomplete="current-password" style="width:100%;font-size:16px">
      </label>
      <button type="submit" style="background:var(--accent);color:#111">Sign in with email</button>
      <button type="button" style="background:transparent;color:#ffa37a;padding:8px">Create an account</button>
    </form>
    <p role="status" aria-live="polite"></p>`
  const form=panel.querySelector('form')
  const {email,password}=form.elements
  const [submit,toggle]=form.querySelectorAll('button')
  const status=panel.querySelector('[role=status]')
  const guest=container.querySelector('#guest')
  if(guest)guest.before(panel)
  else container.append(panel)

  if(!auth){
    form.remove()
    status.textContent='Email sign-in is not configured for this build.'
    return
  }

  let signup=false
  function setMode(create){
    signup=create
    password.value=''
    password.autocomplete=create?'new-password':'current-password'
    submit.textContent=create?'Sign up with email':'Sign in with email'
    toggle.textContent=create?'Already have an account? Sign in':'Create an account'
  }
  toggle.onclick=()=>{
    setMode(!signup)
    status.textContent=''
    if(email.value)password.focus()
    else email.focus()
  }

  form.onsubmit=async event=>{
    event.preventDefault()
    if(submit.disabled)return
    const credentials={email:email.value.trim(),password:password.value}
    setBusy(true)
    container.querySelector('#authInfo').textContent=''
    status.textContent=signup?'Creating account…':'Signing in…'
    try{
      const {data,error}=signup
        ?await auth.signUp({...credentials,options:{emailRedirectTo:location.origin+'/'}})
        :await auth.signInWithPassword(credentials)
      if(error)throw error
      if(data?.session){
        localStorage.removeItem('sw.guest')
        location.replace('/')
        return
      }
      if(signup){
        setMode(false)
        status.textContent='Check your inbox for a verification link. Open it in this browser, then sign in if prompted.'
      }else{
        status.textContent='Unable to start a session. Please try again.'
      }
    }catch(error){
      if(error?.code==='email_not_confirmed'){
        status.textContent='Verify your email using the link in your inbox, then sign in.'
      }else if(error?.code==='email_provider_disabled'){
        status.textContent='Email sign-in is not enabled. Try another option or continue as guest.'
      }else if(error?.code==='signup_disabled'){
        status.textContent='New accounts are disabled. Sign in with an existing account or continue as guest.'
      }else if(error?.status===429){
        status.textContent='Too many attempts. Please wait and try again.'
      }else if(error?.code==='weak_password'){
        status.textContent='Choose a longer, stronger password and try again.'
      }else{
        status.textContent=signup?'Unable to sign up. Check your details or try signing in.':'Unable to sign in. Check your email and password and try again.'
      }
    }finally{
      password.value=''
      setBusy(false)
    }
  }
}
