const $=s=>document.querySelector(s)
const repo='https://github.com/Tekwiz17/SimplePrint'
const page=location.pathname.split('/')[1].replace('.html','')
const scan=page==='simplescan'
const product=scan?'SimpleScan':'SimplePrint'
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
   ['scanning','Capture a page','Press Scan and leave the page in place while the scanner works. The document animation shows activity, not a progress percentage.'],
   ['preview','Decide what to keep','Check the entire page before adding it. Rotate it, retake it or choose Add Page to keep it.'],
   ['crop','Adjust the edges','Use Find Edges or drag the green handles around the part you want to keep. Choose Apply Crop.'],
   ['review','Build one PDF','Scan another page or add a PDF or image. Arrange pages in the sidebar, then save the PDF with optional text recognition.']
  ]]
 ]
}
function detail(){
 const chapters=tours[page]
 const links=chapters.map(([title],i)=>`<a href="#chapter-${i}">${title} ↓</a>`).join('')
 const sections=chapters.map(([title,steps],i)=>`
  <section class="chapter" id="chapter-${i}"><h2>${title}</h2>
  <div class="frames">${steps.map(([id,heading,copy],j)=>`
   <figure>
    <a class="window ${scan?'mint':''}" href="/${id}.webp" aria-label="Enlarge screenshot — ${heading}">
      <img loading="${!i&&!j?'eager':'lazy'}" src="/${id}.webp" alt="${heading}">
    </a>
    <figcaption><h3>${heading}</h3><p>${copy}</p></figcaption>
   </figure>`).join('')}</div></section>`).join('')
 return '<img class="appicon" alt="" src="/'+app.icon+'.svg">'+intro(product,scan?'Install SimplePrint to use SimpleScan. Both apps come in one download.':'Preview your pages, choose a printer and check how much paper you’ll use.','<div class="buttons">'+button+source+'</div>')+
  '<div class="chapters">'+links+'</div>'+sections+
  '<p class="note">Screenshots show sample documents. Device details are hidden. Some screens show earlier versions.</p><div class="buttons">'+button+'<a class="link" href="/'+(scan?'simpleprint':'simplescan')+'">Explore '+(scan?'SimplePrint':'SimpleScan')+' →</a></div>'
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

if(!matchMedia('(prefers-reduced-motion: reduce)').matches){
 const cards=document.querySelectorAll('.card .shot')
 addEventListener('scroll',()=>cards.forEach((e,i)=>e.style.setProperty('--shift',Math.min(7,scrollY*.035)*(i?1:-1)+'px')),{passive:true})
 const io=new IntersectionObserver(entries=>entries.forEach(e=>{if(e.isIntersecting){e.target.classList.add('reveal');io.unobserve(e.target)}}))
 document.querySelectorAll('figure,.section').forEach(el=>io.observe(el))
}
