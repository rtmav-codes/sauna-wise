import {clock,modes} from './model.js'

export function analytics(item,log){
  const same=log.filter(x=>x.mode===item.mode)
  const prior=same.slice(1)
  const mean=prior.length?prior.reduce((sum,x)=>sum+x.ms,0)/prior.length:null
  const diff=mean===null?null:Math.round((item.ms-mean)/1000)
  const stages=item.splits.map((end,i)=>({label:modes[i%2*2],ms:end-(item.splits[i-1]??0)}))
  const facts=diff===null?'This is your first recorded '+modes[item.mode].toLowerCase()+' session.':
    !diff?'Your time matched your previous average to the nearest second.':
    'Your session was '+clock(Math.abs(diff)*1000)+(diff>0?' longer':' shorter')+' than your previous average of '+clock(mean)+'.'
  return {stages,mean,facts,count:same.length}
}

export async function summarize(item,stats){
  if(!window.LanguageModel)return
  const options={expectedOutputs:[{type:'text',languages:['en']}]}
  if(await LanguageModel.availability(options)!=='available')return
  const model=await LanguageModel.create(options)
  try{
    return await model.prompt(`Write one short, neutral English recap using only these recorded facts. Times are minutes:seconds. Do not provide advice, diagnoses or health claims. Mode ${modes[item.mode]}, duration ${clock(item.ms)}, sessions recorded ${stats.count}. ${stats.facts}`)
  }finally{model.destroy()}
}
