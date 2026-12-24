import {clock,modes,postForWorkout,publishWorkout,setWorkoutHidden} from './model.js'
const dialog=document.getElementById('composer')
const form=document.getElementById('publish')
const photo=document.getElementById('photo')
const preview=document.getElementById('previewPhoto')
const send=document.getElementById('sendPost')
const error=document.getElementById('postError')

async function thumbnail(file){
  if(!['image/jpeg','image/png','image/webp'].includes(file.type)||file.size>12*1024*1024)
    throw Error('Choose a JPEG, PNG or WebP under 12 MB.')
  const image=await createImageBitmap(file)
  const factor=Math.min(1,780/Math.max(image.width,image.height))
  const canvas=document.createElement('canvas')
  canvas.width=Math.max(1,Math.round(image.width*factor))
  canvas.height=Math.max(1,Math.round(image.height*factor))
  canvas.getContext('2d').drawImage(image,0,0,canvas.width,canvas.height)
  image.close()
  return canvas.toDataURL('image/jpeg',0.75)
}

export function compose(item,data,save,onShared){
  const existing=postForWorkout(data,item)
  form.reset()
  send.disabled=false
  send.textContent=existing?'Save changes':'Share to feed'
  document.getElementById('composeTitle').textContent=existing?'Edit post':'Share workout'
  form.elements.caption.value=existing?.caption ?? ''
  error.textContent=''
  preview.hidden=!existing?.photo
  if(existing?.photo)preview.src=existing.photo
  else preview.removeAttribute('src')
  document.getElementById('postStats').textContent=modes[item.mode]+' · '+clock(item.ms)+' · '+new Date(item.date).toLocaleDateString()
  form.elements.visibility.value=existing?.visibility ?? (['public','followers'].includes(data.visibility)?data.visibility:'')
  document.getElementById('keepPrivate').onclick=()=>dialog.close()
  photo.onchange=async()=>{
    const file=photo.files[0]
    preview.hidden=true
    error.textContent=''
    if(!file){send.disabled=false;return}
    send.disabled=true
    try{
      const url=await thumbnail(file)
      if(photo.files[0]!==file)return
      preview.src=url
      preview.hidden=false
    }catch(e){
      if(photo.files[0]!==file)return
      error.textContent=e.name==='Error'?e.message:'Unable to read that photo.'
      photo.value=''
    }finally{if(!photo.files.length||photo.files[0]===file)send.disabled=false}
  }
  form.onsubmit=e=>{
    e.preventDefault()
    if(send.disabled)return
    const restore = setWorkoutHidden(data,item.date,false)
    const post=publishWorkout(data,item)
    const previous={...post}
    Object.assign(post,{visibility:form.elements.visibility.value,
      caption:form.elements.caption.value.trim(),photo:preview.hidden?previous.photo:preview.src})
    if(!save()){
      if(existing)Object.assign(post,previous)
      else data.posts.shift()
      restore()
      error.textContent='Browser storage is full. Remove the photo or free space and retry.'
      return
    }
    dialog.close()
    onShared()
  }
  dialog.showModal()
}
