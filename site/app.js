const $=s=>document.querySelector(s)
const repo='https://github.com/Tekwiz17/SimplePrint'
const page=location.pathname.split('/')[1].replace('.html','')
const scan=page==='simplescan'
const product=scan?'SimpleScan':'SimplePrint'
const apps=[
 {name:'SimplePrint',icon:'print',shot:'destination',desc:'Skip blank pages and rearrange a PDF before printing.'},
 {name:'SimpleScan',icon:'scan',shot:'scan',desc:'Scan, crop and save searchable PDFs on your Mac.',parent:'SimplePrint'}
]
const app=apps.find(a=>a.name.toLowerCase()===page)
const selected=apps.find(a=>a.name.toLowerCase()===new URLSearchParams(location.search).get('app'))
const button='<a class="pill" href="/install?app='+page+'">Install '+(app?.parent||product)+' ↓</a>'
const source='<a class="link github" href="'+repo+'"><img src="/github.svg" width="20" alt="">View source</a>'
function intro(title,sub,links=''){
 return '<header class="intro reveal"><h1>'+title+'</h1><p>'+sub+'</p>'+links+'</header>'
}
function home(){
 return intro('SimpleSuite Apps','Print just the pages you need. Turn scans into searchable PDFs. Free and open source for Mac.')+'<div class="shelf">'+apps.map(({name,icon,shot,desc,parent})=>
  `<a href="/${name.toLowerCase()}" class="card ${icon}"><div class="identity"><img src="/${icon}.svg" alt=""><h2>${name}</h2></div><p>${desc}</p><span class="arrow" aria-hidden="true">↗</span><div class="shot"><img src="/${shot}.webp" alt="${name} window"></div><div class="caption">${parent?'Included with '+parent:'macOS 14 or later'}<strong>Explore →</strong></div></a>`).join('')+'</div>'+highlights()
}
const tours={
 simpleprint:[
  ['Print a document',[
   ['start','Start with ⌘P','Choose SimplePrint as the destination in your app and click Print. The document opens in SimplePrint before anything goes to paper.'],
   ['destination','Pick the real printer','Choose the printer, pages and copies. Check the preview and sheet count before sending the job.'],
   ['routes','Switch connections','For a merged printer, choose Wireless or USB beside its name. A dimmed connection is unavailable.'],
   ['print','Make a final page check','Open Edit pages to skip blanks and change the page order. Use the export button to save the result as a PDF.'],
   ['paper','Find the right paper','Search by name or dimensions. Star a favorite size or save a custom size for this printer.'],
   ['advanced','Fit more on each sheet','Open Advanced for scaling, margins and pages per sheet. Tray and quality settings depend on your driver.']
  ]],
  ['Set up your Mac',[
   ['general','Choose your defaults','Set your preferred printer, paper size, color and two-sided printing. Open SimpleScan from the sidebar.'],
   ['presets','Save a routine','Create a preset for a common job, then assign it to the printers that should use it.'],
   ['add','Add a printer','Choose a nearby printer or enter its address. Check the driver before adding the printer to your Mac.'],
   ['ink','Check supplies','Expand a printer to see the ink or toner levels it reports. Offline readings may be out of date.'],
   ['drivers','Find a driver','Check for driver updates, search the supported models or import a custom driver.'],
   ['driver-detail','Compare driver options','Check which driver each connection uses and see whether a manufacturer package is available.'],
   ['diagnostics','Check the receiver','If a preview doesn’t open, check the receiver in Diagnostics. Wait for Listening before sending another document.'],
   ['updates','Keep both apps current','Check for updates here or turn on daily checks. SimplePrint includes the matching SimpleScan version.'],
   ['about','Get support','Check the installed version, read the license or report an issue on GitHub.']
  ]]
 ],
 simplescan:[
  ['Connect a scanner',[
   ['connect','Choose a scanner','Open SimpleScan from SimplePrint Settings. Choose a scanner or leave Auto-connect on to reconnect to your last choice.'],
   ['methods','Try another connection','If a network scanner is missing, choose Other Scanner and enter its address. Start with Auto. Available methods vary by model.'],
   ['scan','Set the resolution and color','Choose the detail you need and select color or grayscale. Scanner default uses the device setting.']
  ]],
  ['Scan and save',[
   ['scanning','Capture a page','Press Scan and leave the page in place while the scanner works. The moving line shows that the scanner is working.'],
   ['preview','Decide what to keep','Check the entire page before adding it. Rotate it, retake it or choose Add Page to keep it.'],
   ['crop','Adjust the edges','Use Find Edges or drag the green handles around the part you want to keep. Choose Apply Crop.'],
   ['review','Build one PDF','Scan another page or add a PDF or image. Arrange pages in the sidebar, then save the PDF with optional text recognition.']
  ]]
 ]
}
const trials=[
 ['Two-sided','duplex','12.30','5.02','Off → Long-edge binding','One-sided → Two-sided','The driver asks how to flip the sheet. SimplePrint uses the long edge for portrait pages.'],
 ['Black & white','gray','10.79','5.81','Grayscale on','Color → Black & white','In macOS, Grayscale is inside Print Settings. SimplePrint puts it beside the preview.'],
 ['Earlier test','earlier','15.86','10.30','Grayscale on','Color → Black & white','An earlier run of the same color change, before the faster print handoff.']
]
function compare(){
 if(scan)return ''
 return `<section class="compare" aria-label="Compare print settings">
 <div class="choices">${trials.map(([label],i)=>`<button aria-pressed="${!i}" data-test="${i}">${label}</button>`).join('')}</div>
 <div id="pair"></div>
 <p class="fine">Total recording times at normal speed, including clicks and pauses. Clips end at different points in setup. They don’t measure time to paper.</p>
 <details><summary>See the old handoff · 8.34 s</summary><p>Watch the wait between clicking Print and seeing the preview in an earlier build.</p>
 <video controls muted playsinline preload="none" poster="/before.webp" src="/before.mp4" aria-label="Earlier SimplePrint handoff"></video></details></section>`
}
function mountTrials(){
 const box=$('#pair')
 function show(i){
  box.querySelectorAll('video').forEach(v=>v.pause())
  const [label,key,a,b,mac,ours,note]=trials[i]
  const clip=(id,name,time,change)=>`<div class="take"><div class="clock">${name}<strong>${time} s</strong></div>
    <video controls playsinline muted preload="none" aria-label="${name}, ${label}" poster="/${key}-${id}.webp" src="/${key}-${id}.mp4"></video>
    <p>${change}</p></div>`
  box.innerHTML='<div class="takes">'+clip('mac','macOS',a,mac)+clip('print','SimplePrint',b,ours)+'</div><div class="playrow"><button class="pill">Play both</button><p>'+note+'</p></div>'
  const videos=[...box.querySelectorAll('video')]
  const button=box.querySelector('button')
  const running=()=>videos.some(v=>!v.paused)
  function update(){
   button.textContent=running()?'Pause both':videos.some(v=>v.ended)?'Replay both':videos.some(v=>v.currentTime>0)?'Resume both':'Play both'
  }
  for(const v of videos)for(const event of ['play','pause','ended','seeked'])v.addEventListener(event,update)
  button.onclick=async()=>{
   if(running()){videos.forEach(v=>v.pause());return}
   const start=videos.some(v=>v.ended)?0:Math.min(...videos.map(v=>v.currentTime))
   try{
    await Promise.all(videos.map(v=>{v.currentTime=start;return v.play()}))
   }catch{
    videos.forEach(v=>v.pause())
    if(button.isConnected)box.querySelector('.playrow p').textContent='Use the controls on each video to play it separately.'
   }
  }
 }
 const buttons=[...document.querySelectorAll('.choices button')]
 buttons.forEach((button,i)=>button.onclick=()=>{
  buttons.forEach(b=>b.setAttribute('aria-pressed',String(b===button)))
  show(i)
 })
 show(0)
}

function walkthrough(){
 if(page!=='simpleprint')return ''
 return `<section class="film" aria-labelledby="film-title">
  <div><h2 id="film-title">From ⌘P to the final preview</h2>
  <a href="/SimplePrint.gif" download>Download GIF ↓</a></div>
  <p id="film-description">Follow a three-page PDF from Preview to SimplePrint. Change the color, adjust scale, skip a page and rotate another.</p>
  <video aria-label="SimplePrint walkthrough" aria-describedby="film-description" controls playsinline muted preload="none" width="1312" height="762" poster="/demo.webp" src="/demo.mp4"></video>
 </section>
 <details class="extraFilm"><summary>Remove a blank page · 32.60 s</summary>
 <p>See how Skip blank pages turns a four-page travel guide into three printed pages in an earlier version.</p>
 <video controls muted playsinline preload="none" width="930" height="428" poster="/blank.webp" src="/blank.mp4" aria-label="Remove a blank page from a travel guide"></video></details>`
}
function detail(){
 const chapters=tours[page]
 const links=chapters.map(([title],i)=>`<a href="#chapter-${i}">${title} ↓</a>`).join('')
 const sections=chapters.map(([title,steps],i)=>`
  <section class="chapter" id="chapter-${i}"><h2>${title}</h2>
  <div class="frames">${steps.map(([id,heading,copy],j)=>`
   <figure id="feature-${id}">
    <a class="window ${scan?'mint':''}" href="/${id}.webp" aria-label="Enlarge screenshot — ${heading}">
      <img loading="${!i&&!j?'eager':'lazy'}" src="/${id}.webp" alt="${heading}">
    </a>
    <figcaption><h3>${heading}</h3><p>${copy}</p></figcaption>
   </figure>`).join('')}</div></section>`).join('')
 return '<img class="appicon" alt="" src="/'+app.icon+'.svg">'+intro(product,scan?'Install SimplePrint to use SimpleScan. Both apps come in one download.':'Remove blank pages, reorder a PDF and check the sheet count before you print on Mac.','<div class="buttons">'+button+source+'</div>')+
  compare()+'<div class="chapters">'+links+'</div>'+walkthrough()+sections+
  '<p class="note">Original screenshots with private details blurred. Some screens show earlier versions.</p><div class="buttons">'+button+'<a class="link" href="/'+(scan?'simpleprint':'simplescan')+'">Explore '+(scan?'SimplePrint':'SimpleScan')+' →</a></div>'
}
function install(){
 return intro('Install SimplePrint',selected?.parent?'SimpleScan comes with SimplePrint. Follow these steps, then open SimpleScan from Settings.':'Includes SimpleScan. Requires macOS 14 or later.')+
 '<section class="section guide"><h2>Direct download</h2><p>This open-source build is ad-hoc signed and isn’t notarized by Apple. Check the GitHub build attestation before opening it.</p><a class="pill" href="'+repo+'/releases/latest/download/SimplePrint.zip">Download SimplePrint.zip ↓</a> &nbsp; <a class="link" href="'+repo+'/blob/main/SECURITY.md#verify-the-download">Verify download ↗</a><ol><li>Unzip the download and move SimplePrint to Applications.</li><li>Open SimplePrint and choose Set Up SimplePrint. macOS asks for administrator approval to add the virtual printer.</li><li>For scanning, choose Open SimpleScan in Settings. You can then pin SimpleScan to the Dock.</li></ol><details><summary>Install with Homebrew</summary><p>The cask clears extended attributes, including quarantine. Review the <a class="link" href="'+repo+'/blob/main/Casks/simpleprint.rb">cask</a> before installing.</p><pre>brew tap tekwiz17/simpleprint '+repo+'\nbrew install --cask tekwiz17/simpleprint/simpleprint</pre></details><a class="link" href="'+repo+'/blob/main/GUIDE.md">Read the guide ↗</a></section>'
}
async function releases(){
 let data=[]
 try{ data=await fetch('/history.json').then(r=>r.json()) }catch{}
 $('#entries').textContent='Loading releases…'
 function render(list){
  $('#entries').replaceChildren()
  for(const row of list){
   const lines=(row.body||'').split('\n').filter(line=>line.trim() && !line.startsWith("#")).filter(line=>selected?.parent ? /scan|searchable PDF|both apps|Homebrew|bundle/i.test(line) : (!/scan|searchable PDF/i.test(line) || /SimplePrint and SimpleScan|both apps|printer defaults/i.test(line)))
   if(!lines.length)continue
   const entry=document.createElement('article')
   entry.className='entry';entry.innerHTML='<div><h3><a class="link"></a></h3><small></small></div><ul></ul>'
   const link=entry.querySelector('a')
   link.textContent=row.tag_name+' ↗';link.href=repo+'/releases/tag/'+encodeURIComponent(row.tag_name)
   entry.querySelector('small').textContent=new Date(row.published_at).toLocaleDateString(undefined,{dateStyle:'long'})
   for(const line of lines){let li=document.createElement('li');li.textContent=line.replace(/^[-*] /,'');entry.querySelector('ul').append(li)}
   $('#entries').append(entry)
  }
  if(!$('#entries').children.length)$('#entries').textContent='Release notes are available on GitHub.'
 }
 render(data)
 try{
  const live=await fetch('https://api.github.com/repos/Tekwiz17/SimplePrint/releases?per_page=12').then(r=>r.json())
  if(Array.isArray(live)){
   const published=live.filter(x=>!x.prerelease&&!x.draft)
   if(published.length)render([...published,...data.filter(d=>!published.some(x=>x.tag_name===d.tag_name))])
  }
 }catch{}
}
$('main').innerHTML=page==='install'?install():page==='changelog'&&selected?intro(selected.name+' changelog','Changes included in the SimplePrint download.')+'<div id="entries"></div><a class="link" href="'+repo+'/releases">All releases on GitHub ↗</a>':app?detail():home()
if(page==='simpleprint'){
 mountTrials()
 document.querySelectorAll('details').forEach(el=>el.addEventListener('toggle',()=>{
  if(!el.open)el.querySelector('video')?.pause()
 }))
}
if(page==='changelog'&&selected)releases()
if(selected && ['install','changelog'].includes(page)){
 const back=document.createElement('a')
 back.href='/'+selected.name.toLowerCase()
 back.className='backlink'
 back.textContent='← '+selected.name
 $('main').prepend(back)
}

if(!matchMedia('(prefers-reduced-motion: reduce)').matches){
 const cards=document.querySelectorAll('.card .shot')
 addEventListener('scroll',()=>cards.forEach((e,i)=>e.style.setProperty('--shift',Math.min(7,scrollY*.035)*(i?1:-1)+'px')),{passive:true})
 const io=new IntersectionObserver(entries=>entries.forEach(e=>{if(e.isIntersecting){e.target.classList.add('reveal');io.unobserve(e.target)}}))
 document.querySelectorAll('figure,.section').forEach(el=>io.observe(el))
}


function setupViewer(){
 const links=[...document.querySelectorAll('.window')]
 if(!links.length || !window.HTMLDialogElement)return
 const dialog=document.createElement('dialog')
 dialog.className='viewer'
 dialog.setAttribute('aria-labelledby','photo-title')
 dialog.innerHTML=`<div class="viewerbar">
  <button aria-label="Previous screenshot">←</button>
  <span id="position"></span>
  <button aria-label="Next screenshot">→</button>
  <a target="_blank" rel="noopener">Full size ↗</a>
  <button autofocus aria-label="Close screenshot">×</button>
 </div><img alt=""><div aria-live="polite"><h3 id="photo-title"></h3><p></p></div>`
 document.body.append(dialog)
 const [prev,next,close]=dialog.querySelectorAll('button')
 let index=0
 function show(i){
  index=(i+links.length)%links.length
  const link=links[index],caption=link.nextElementSibling
  dialog.querySelector('img').src=link.href
  dialog.querySelector('img').alt=link.querySelector('img').alt
  dialog.querySelector('a').href=link.href
  dialog.querySelector('h3').textContent=caption.querySelector('h3').textContent
  dialog.querySelector('p').textContent=caption.querySelector('p').textContent
  dialog.querySelector('#position').textContent=(index+1)+' / '+links.length
 }
 links.forEach((link,i)=>link.addEventListener('click',e=>{
  if(e.metaKey||e.ctrlKey||e.shiftKey||e.altKey)return
  e.preventDefault()
  show(i)
  dialog.showModal()
 }))
 prev.onclick=()=>show(index-1)
 next.onclick=()=>show(index+1)
 close.onclick=()=>dialog.close()
 dialog.onkeydown=e=>{
  if(e.key==='ArrowRight'||e.key==='ArrowLeft'){
   e.preventDefault()
   show(index+(e.key==='ArrowRight'?1:-1))
  }
 }
 dialog.onclick=e=>{
  const box=dialog.getBoundingClientRect()
  if(e.clientX<box.left||e.clientX>box.right||e.clientY<box.top||e.clientY>box.bottom)dialog.close()
 }
}
setupViewer()

function highlights(){
 const picks=['paper','print','crop','review']
 const items=picks.map((id,i)=>{
  const {name,icon}=apps[i<2?0:1]
  const slug=name.toLowerCase()
  const [,title,copy]=tours[slug].flatMap(([,steps])=>steps).find(step=>step[0]===id)
  return {image:`<img src="/${id}.webp" alt="${title}" fetchpriority="low">`,
   caption:`<div class="moment"><small><img src="/${icon}.svg" alt="">${name}</small>
    <h3>${title}</h3><p>${copy}</p><a href="/${slug}#feature-${id}">Explore ${name} →</a></div>`}
 })
 return `<section class="highlights"><h2>Inside the apps</h2>
  <div class="reel"><div class="stage">${items.map(x=>x.image).join('')}<div class="meter" aria-hidden="true"></div></div>
  <div>${items.map(x=>x.caption).join('')}</div></div></section>`
}

const reel=$('.reel')
const chapters=[...document.querySelectorAll('.chapter')]
const jumps=[...document.querySelectorAll('.chapters a')]
if(reel){
 const stage=$('.stage')
 const images=[...stage.querySelectorAll('img')]
 const moments=[...document.querySelectorAll('.moment')]
 const wide=matchMedia('(min-width:850px) and (min-height:610px) and (prefers-reduced-motion:no-preference)')
 function layout(){
  images.forEach((img,i)=>wide.matches?stage.insertBefore(img,$('.meter')):moments[i].prepend(img))
  schedule()
 }
 function paint(){
  if(!wide.matches)return
  const distances=moments.map(m=>{
   const rect=m.getBoundingClientRect()
   return Math.abs(rect.top+rect.height/2-innerHeight/2)
  })
  const current=distances.indexOf(Math.min(...distances))
  images.forEach((img,i)=>img.classList.toggle('front',i===current))
  stage.classList.toggle('green',current>=2)
  stage.style.setProperty('--step',(current+1)/images.length)
 }
 let pending=false
 function schedule(){
  if(pending)return
  pending=true
  requestAnimationFrame(()=>{pending=false;paint()})
 }
 wide.addEventListener('change',layout)
 addEventListener('scroll',schedule,{passive:true})
 addEventListener('resize',schedule)
 layout()
}
if(chapters.length){
 function track(){
  const active=chapters.filter(el=>el.getBoundingClientRect().top<innerHeight*.38).length-1
  jumps.forEach((el,i)=>i===active?el.setAttribute('aria-current','location'):el.removeAttribute('aria-current'))
 }
 addEventListener('scroll',track,{passive:true})
 addEventListener('resize',track)
 track()
}
