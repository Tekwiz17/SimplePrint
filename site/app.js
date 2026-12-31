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
const download = repo+'/releases/latest/download/SimplePrint.zip'
const getMac = `<a class="pill" href="${download}"><svg width="18" height="18" viewBox="0 0 20 20" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M10 2v11m-4-4 4 4 4-4M3 13v4h14v-4"/></svg>Download for Mac</a>`
function home(){
 document.body.classList.add('home')
 return `<header class="welcome">
 <div class="twins">${apps.map(a=>`<a href="/${a.name.toLowerCase()}"><img src="/${a.icon}.svg" alt="${a.name}"></a>`).join('')}</div>
 <h1>A better way to print<br>and scan on Mac.</h1>
 <p>Put your favorite print settings within reach. Scan straight to a searchable PDF without a bulky printer suite.</p>
 <div class="buttons">${getMac}<a href="/install?app=simpleprint" class="steps">How to install <span aria-hidden="true">›</span></a></div>
 <small>Free and open source forever. &nbsp;·&nbsp; macOS 14+</small>
 <div class="desktop">${apps.map(a=>`<a href="/${a.name.toLowerCase()}" class="shot ${a.icon}Shot"><img fetchpriority="high" src="/${a.shot}.webp" alt="Explore ${a.name}"></a>`).join('')}</div>
 </header>
 <section class="products" aria-label="Mac apps">
 ${apps.map(a=>`<article><div class="identity"><img src="/${a.icon}.svg" alt=""><h2>${a.name}</h2></div>
 <p>${a.parent?'Scan, crop and combine pages on your Mac. Save a searchable PDF. SimpleScan comes with SimplePrint.':'A better print dialog for macOS, powered by a virtual printer. Press ⌘P, choose SimplePrint and edit your pages before you print.'}</p>
 <a class="steps" href="/${a.name.toLowerCase()}">Explore ${a.name} ›</a></article>`).join('')}
 </section>
 ${highlights()}
 <section id="faq"><h2>Questions</h2>
 <details><summary>Does SimplePrint replace the Mac print dialog?</summary><p>You still start with ⌘P. Choose SimplePrint as the printer, leave all pages and one copy selected, then click Print. Your document opens in SimplePrint, where you choose the real printer and settings.</p></details>
 <details><summary>Will my printer or scanner work?</summary><p>SimplePrint uses printers already set up on your Mac. Settings vary by driver. SimpleScan supports compatible USB and network scanners, including AirScan and WSD devices. Some models need a manufacturer driver. <a href="${repo}/blob/main/GUIDE.md#simplescan">Check scanning options ↗</a></p></details>
 <details><summary>How do I open SimpleScan?</summary><p>Install SimplePrint and choose Open SimpleScan in Settings. After that you can launch SimpleScan from Spotlight or keep it in the Dock.</p></details>
 <details><summary>Where do my documents go?</summary><p>Processing stays on your Mac. Print jobs go to the printer you choose. macOS can spool print jobs to disk, and SimpleScan keeps originals in Pictures/SimpleScan.</p></details>
 <details><summary>Why does macOS show a warning?</summary><p>SimplePrint is ad-hoc signed and isn’t notarized by Apple. You can <a href="${repo}/blob/main/SECURITY.md">verify the GitHub build</a> before opening it. Setting up the virtual printer requires administrator approval.</p></details>
 </section>
 <section class="closing"><h2>Get SimplePrint</h2><p>Includes SimpleScan. Free and open source forever.</p><div class="buttons">${getMac}${source}</div><a class="steps" href="/install?app=simpleprint">Installation guide ›</a></section>`
}
const tours={
 simpleprint:[
  ['Print a document',[
   ['start','Start with ⌘P','Choose SimplePrint as the destination in your app and click Print. The document opens in SimplePrint before anything goes to paper.'],
   ['destination','Pick the real printer','Choose the printer, pages and copies. Check the preview and sheet count before sending the job.'],
   ['routes','Switch connections','Pick your printer once. For a merged printer, switch between USB and Network below Destination. A dimmed connection is unavailable.'],
   ['print','Make a final page check','Open Edit pages to skip blanks and change the page order. Use the export button to save the result as a PDF.'],
   ['paper','Find the right paper','Search by name or dimensions. Star a favorite size or save a custom size for this printer.'],
   ['advanced','Fit more on each sheet','Open Advanced for scaling, margins and pages per sheet. Choose a tray and paper type, or turn on Quiet Mode for late-night printing when your driver supports it.']
  ]],
  ['Set up your Mac',[
   ['general','Choose your defaults','Set your preferred printer, paper size, color and two-sided printing. Open SimpleScan from the sidebar.'],
   ['presets','Save a routine','Save a layout you use often. A dot beside its name shows when you’ve made changes. Update it or save a new preset.'],
   ['add','Add a printer','Choose a nearby printer or enter its address. Check the driver before adding the printer to your Mac.'],
   ['ink','Check supplies','Expand a printer to see the ink or toner levels it reports. Offline readings may be out of date.'],
   ['drivers','Find a driver','Check for driver updates, search the supported models or import a custom driver.'],
   ['driver-detail','Compare driver options','Check which driver each connection uses and see whether a manufacturer package is available.'],
   ['diagnostics','Check your printer','Check the receiver and driver capabilities in Diagnostics. In Maintenance, supported printers can print a test page, refresh supplies or clean the printhead.'],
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
]
function compare(){
 if(scan)return ''
 return `<section class="compare" id="comparison" aria-labelledby="comparison-title"><h2 id="comparison-title">Compare with macOS</h2>
 <div class="choices">${trials.map(([label],i)=>`<button aria-pressed="${!i}" data-test="${i}">${label}</button>`).join('')}</div>
 <div id="pair"></div>
 <p class="fine">Total recording times at normal speed, including clicks and pauses. Clips end at different points in setup. They don’t measure time to paper.</p>
 </section>`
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
 return '<img class="appicon" alt="" src="/'+app.icon+'.svg">'+intro(product,scan?'Scan, crop and combine pages into a searchable PDF on your Mac. Included with SimplePrint.':'A better print dialog for macOS, powered by a virtual printer. Skip blank pages, rearrange your PDF and see the sheet count before you print.','<div class="buttons">'+button+source+'</div>')+
  compare()+'<div class="chapters">'+links+'</div>'+walkthrough()+sections+
  '<p class="note">Native screenshots use demo devices or have private details blurred. Some screens show earlier versions.</p><div class="buttons">'+button+'<a class="link" href="/'+(scan?'simpleprint':'simplescan')+'">Explore '+(scan?'SimplePrint':'SimpleScan')+' →</a></div>'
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
if(location.hash==='#faq')$('#faq')?.scrollIntoView()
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
 const cards=document.querySelectorAll('.desktop .shot')
 addEventListener('scroll',()=>cards.forEach((e,i)=>e.style.setProperty('--shift',Math.min(24,scrollY*.055)*(i?1:-1)+'px')),{passive:true})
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
 const picks=['print','paper','crop','review']
 const items=picks.map((id,i)=>{
  const {name,icon}=apps[i<2?0:1]
  const slug=name.toLowerCase()
  const [,title,copy]=tours[slug].flatMap(([,steps])=>steps).find(step=>step[0]===id)
  return {image:`<img src="/${id}.webp" alt="${title}" fetchpriority="low">`,
   caption:`<div class="moment"><small><img src="/${icon}.svg" alt="">${name}</small>
    <h3>${title}</h3><p>${copy}</p><a href="/${slug}#feature-${id}">Explore ${name} →</a></div>`}
 })
 return `<section class="highlights"><h2>From paper to PDF and back.</h2>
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
