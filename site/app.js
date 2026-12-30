const $=s=>document.querySelector(s)
const repo='https://github.com/Tekwiz17/SimplePrint'
const page=location.pathname.split('/')[1].replace('.html','')
const scan=page==='simplescan'
const product=scan?'SimpleScan':'SimplePrint'
const samples=['art','flora','trails']
const sheet='<div class="sheet"><img alt="Sierra, a sample field guide with a mountain sunset" src="/art.svg"><i class="beam"></i></div>'
const apps=[
 {name:'SimplePrint',icon:'print',desc:'Preview pages and set up your print job.'},
 {name:'SimpleScan',icon:'scan',desc:'Turn scanned pages into searchable PDFs.',parent:'SimplePrint'}
]
const app=apps.find(a=>a.name.toLowerCase()===page)
const selected=apps.find(a=>a.name.toLowerCase()===new URLSearchParams(location.search).get('app'))
const button='<a class="pill" href="/install?app='+page+'">Install '+(app?.parent||product)+' ↓</a>'
const source='<a class="link github" href="'+repo+'"><img src="/github.svg" width="20" alt="">View source</a>'
function intro(title,sub,links=''){
 return '<header class="intro reveal"><h1>'+title+'</h1><p>'+sub+'</p>'+links+'</header>'
}
function home(){
 return intro('SimpleSuite Apps','Free, open-source tools for Mac.')+'<div class="shelf">'+apps.map(({name,icon,desc,parent})=>
  `<a href="/${name.toLowerCase()}" class="card ${icon}"><div class="identity"><img src="/${icon}.svg" alt=""><h2>${name}</h2></div><p>${desc}</p><span class="arrow" aria-hidden="true">↗</span><div class="shot"><img src="/${icon==='scan'?'idle':icon}.webp" alt="${name} window">${icon==='scan'?'<i></i>':''}</div><div class="caption">${parent?'Included with '+parent:'macOS 14 or later'}<strong>Explore →</strong></div></a>`).join('')+'</div>'
}
function gallery(){
 const frames=scan?['scan','review']:['print']
 return '<section class="gallery"><h2>Inside '+product+'</h2><p>App screenshots with sample documents.</p>'+frames.map(key=>'<a href="/'+key+'.webp"><img loading="lazy" alt="'+({scan:'Connected scanner',review:'Review three pages before saving a PDF',print:'Choose pages, paper size and two-sided printing'})[key]+'" src="/'+key+'.webp"></a>').join('')+'</section>'
}
function segment(label,values){
 return '<label>'+label+'</label><div class="seg" role="group" aria-label="'+label+'">'+values.map((v,i)=>'<button aria-pressed="'+(!i)+'">'+v+'</button>').join('')+'</div>'
}
function detail(){
 const features=scan?[
 ['Find your scanner','Pick a scanner or check a printer from SimplePrint. Network support varies by model.'],
 ['Keep the right edges','Find the page edges, then adjust the crop handles before adding the page.'],
 ['Search your scans','Reorder pages and request text recognition on your Mac when saving a PDF.']
 ]:[
 ['Start with ⌘P','Pick SimplePrint in the Mac print dialog. Choose your actual printer in the preview.'],
 ['Choose your pages','Skip blanks, rotate individual pages and drag them into the right order.'],
 ['Remember the details','Save presets for common jobs and set a preferred printer. Export a PDF without printing.']]
 const controls=scan?'<h3>Scan a sample</h3>'+segment('Color mode',['Color','Grayscale'])+'<div class="buttons"><button id="crop">Crop</button><button id="rotate">Rotate</button></div><button class="action" id="capture">Scan page</button><button class="action" id="add" hidden>Add page</button><output aria-live="polite">Ready to scan</output>':'<h3>Print preview</h3>'+segment('Pages per sheet',['1','2','4'])+segment('Sides',['One-sided','Two-sided'])+segment('Color',['Color','Black & white'])+'<label for="copies">Copies</label><input id="copies" type="range" min="1" max="8" value="1"><output aria-live="polite"></output>'
 return '<img class="appicon" alt="" src="/'+app.icon+'.svg">'+intro(product,scan?'Install SimplePrint to use SimpleScan. Both apps come in one download.':'Preview the pages you need and see how much paper you’ll use.','<div class="buttons">'+button+source+'</div>')+
 '<section class="demo '+(scan?'scan':'')+'"><div class="bar"><b>Interactive preview</b><button id="reset">Reset ↻</button></div><div class="grid"><div class="scene">'+sheet+'</div><div class="panel">'+controls+'</div></div></section><p class="note">Sample document only. This demo stays in your browser.</p><div class="features">'+features.map(([title,desc])=>'<section><h3>'+title+'</h3><p>'+desc+'</p></section>').join('')+'</div><a class="link" href="/'+(scan?'simpleprint':'simplescan')+'">Explore '+(scan?'SimplePrint':'SimpleScan')+' →</a>'+gallery()
}
function demo(){
 const paper=$('.sheet'),out=$('output'),beam=$('.beam')
 let angle=0,count=0,timer
 beam.hidden=!scan
 function update(){
  const values=[...document.querySelectorAll('[aria-pressed=true]')].map(el=>el.textContent)
  paper.classList.toggle('mono',values.includes('Grayscale')||values.includes('Black & white'))
  if(scan)return
  const n=Number(values[0]),copies=Number($('#copies').value),total=Math.ceil(8/n/(values[1]==='Two-sided'?2:1))*copies
  paper.className='sheet n'+n+(values[2]==='Color'?'':' mono')
  paper.innerHTML=Array.from({length:n},(_,i)=>`<img src="/${samples[i%samples.length]}.svg" alt="Sample page ${i+1}">`).join('')
  out.textContent=copies+' × 8 pages · '+total+(total===1?' sheet':' sheets')
 }
 document.querySelectorAll('.seg button').forEach(btn=>btn.onclick=()=>{
   for(const b of btn.parentElement.children)b.setAttribute('aria-pressed',String(b===btn))
   update()
 })
 $('#reset').onclick=()=>{clearTimeout(timer);$('main').innerHTML=detail();demo()}
 if(!scan){$('#copies').oninput=update;update();return}
 $('#rotate').onclick=()=>paper.style.setProperty('--angle',(angle+=90)+'deg')
 $('#crop').onclick=()=>{$('#crop').textContent=paper.classList.toggle('cropped')?'Undo crop':'Crop'}
 $('#capture').onclick=()=>{
  $('#add').hidden=true
  if($('#capture').textContent==='Scan another page'){
   angle=0
   paper.style.setProperty('--angle','0deg')
   paper.classList.remove('cropped')
   $('#crop').textContent='Crop'
   paper.querySelector('img').src='/'+samples[count%samples.length]+'.svg'
   paper.querySelector('img').alt='Sample page '+(count+1)
  }
  beam.hidden=false;$('#capture').disabled=true;out.textContent='Scanning…'
  timer=setTimeout(()=>{beam.hidden=!scan;$('#capture').disabled=false;$('#capture').textContent='Retake';$('#add').hidden=false;out.textContent='Review your scan before adding it.'},1350)
 }
 $('#add').onclick=()=>{count++;out.textContent=count+(count===1?' page added':' pages added');$('#add').hidden=true;$('#capture').textContent='Scan another page'}
}
function install(){
 return intro('Install SimplePrint',selected?.parent?'SimpleScan comes with SimplePrint. Follow these steps, then open SimpleScan from Settings.':'Includes SimpleScan. Requires macOS 14 or later.')+
 '<section class="section guide"><h2>Direct download</h2><p>This open-source build is ad-hoc signed and isn’t notarized by Apple. Check the GitHub build attestation before opening it.</p><a class="pill" href="'+repo+'/releases/latest/download/SimplePrint.zip">Download SimplePrint.zip ↓</a> &nbsp; <a class="link" href="'+repo+'#verify-the-download">Verify download ↗</a><ol><li>Unzip the download and move SimplePrint to Applications.</li><li>Open SimplePrint and choose Set Up SimplePrint. macOS asks for administrator approval to add the virtual printer.</li><li>Click Open SimpleScan in Settings to install the companion.</li></ol><h3>Prefer Homebrew?</h3><p>The cask clears extended attributes, including quarantine. Review the <a class="link" href="'+repo+'/blob/main/Casks/simpleprint.rb">cask</a> before installing.</p><pre>brew tap tekwiz17/simpleprint '+repo+'\nbrew install --cask tekwiz17/simpleprint/simpleprint</pre><a class="link" href="'+repo+'/blob/main/GUIDE.md">Read the guide ↗</a></section>'
}
async function releases(){
 let data=await fetch('/history.json').then(r=>r.json())
 function render(list){
  $('#entries').replaceChildren()
  for(const row of list){
   const lines=(row.body||'').split('\n').filter(line=>line.trim() && !line.startsWith("#")).filter(line=>selected?.parent?/scan|searchable PDF|both apps|Homebrew|bundle/i.test(line):!/^(?:- )?(?:SimpleScan|The scan line|Show only matching USB|Guided scanner)/i.test(line))
   if(!lines.length)continue
   const entry=document.createElement('article')
   entry.className='entry';entry.innerHTML='<div><h3><a class="link"></a></h3><small></small></div><ul></ul>'
   const link=entry.querySelector('a')
   link.textContent=row.tag_name+' ↗';link.href=repo+'/releases/tag/'+encodeURIComponent(row.tag_name)
   entry.querySelector('small').textContent=new Date(row.published_at).toLocaleDateString(undefined,{dateStyle:'long'})
   for(const line of lines){let li=document.createElement('li');li.textContent=line.replace(/^[-*] /,'');entry.querySelector('ul').append(li)}
   $('#entries').append(entry)
  }
 }
 render(data)
 try{
  const live=await fetch('https://api.github.com/repos/Tekwiz17/SimplePrint/releases?per_page=12').then(r=>r.json())
  if(Array.isArray(live)&&live.length)render(live.filter(x=>!x.prerelease&&!x.draft).map(x=>data.find(y=>y.tag_name===x.tag_name)||x))
 }catch{}
}
$('main').innerHTML=page==='install'?install():page==='changelog'&&selected?intro(selected.name+' changelog','Changes included in the SimplePrint download.')+'<div id="entries"></div><a class="link" href="'+repo+'/releases">All releases on GitHub ↗</a>':app?detail():home()
if(page==='changelog'&&selected)releases()
if(['simpleprint','simplescan'].includes(page))demo()
if(!matchMedia('(prefers-reduced-motion: reduce)').matches){
 const cards=document.querySelectorAll('.card .shot')
 addEventListener('scroll',()=>cards.forEach((e,i)=>e.style.setProperty('--shift',Math.min(7,scrollY*.035)*(i?1:-1)+'px')),{passive:true})
 const io=new IntersectionObserver(entries=>entries.forEach(e=>{if(e.isIntersecting){e.target.classList.add('reveal');io.unobserve(e.target)}}))
 document.querySelectorAll('.features section,.section').forEach(el=>io.observe(el))
}
