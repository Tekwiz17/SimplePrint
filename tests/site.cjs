const { chromium } = require('playwright-core')
const assert = require('node:assert/strict')
;(async () => {
  const browser = await chromium.launch({executablePath:'/usr/bin/google-chrome',args:['--no-sandbox']})
  try {
    const page = await browser.newPage()
    const errors = []
    page.on('pageerror', e => errors.push(e.message))
    await page.route('**/*', route => {
      const u = new URL(route.request().url())
      if (u.hostname !== 'local') return route.abort()
      let file = u.pathname.slice(1) || 'index'
      if (!file.includes('.')) file += '.html'
      return route.fulfill({path:file})
    })
    for (const width of [1280,375,320]) {
      await page.setViewportSize({width,height:850})
      await page.emulateMedia({reducedMotion:width===320?'reduce':'no-preference'})
      for (const path of ['','simpleprint','simplescan','install?app=simplescan','changelog','changelog?app=simpleprint','changelog?app=simplescan']) {
        await page.goto('http://local/'+path)
        if(path.startsWith('changelog?')) await page.locator('.entry li').first().waitFor()
        assert.equal(await page.title(),'SimpleSuite Apps')
        assert(await page.evaluate(()=>document.body.scrollWidth<=innerWidth),path+' at '+width)
        if(!path || path==='changelog') {
          assert.equal(await page.locator('a[href*="changelog"]').count(),0)
          assert.doesNotMatch(await page.locator('main').innerText(),/one (free )?download/i)
          assert.equal(await page.locator('.shot img').count(),2)
          assert(await page.evaluate(()=>[...document.querySelectorAll(".shot img")].every(img=>img.width<=img.parentElement.clientWidth+1)))
          assert(await page.evaluate(()=>[...document.images].every(i=>i.naturalWidth>0)))
          if(!path) {
            assert.equal(await page.locator('.moment').count(),4)
            assert.equal(await page.locator('.moment > img').count(),width===1280?0:4)
            await page.waitForTimeout(750)
            await page.screenshot({path:'/tmp/'+width+'.png',fullPage:true})
            if(width===1280){
              await page.locator('.moment').nth(2).evaluate(el=>el.scrollIntoView({block:'center',behavior:'instant'}))
              await page.waitForSelector('.stage.green .front[src="/crop.webp"]')
              await page.waitForTimeout(650)
              await page.screenshot({path:'/tmp/tour.png'})
              await page.emulateMedia({reducedMotion:'reduce'})
              await page.waitForSelector('.moment > img')
              await page.emulateMedia({reducedMotion:'no-preference'})
              await page.waitForSelector('.stage .front')
            }
          }
        }
        if(path==='simpleprint') {
          assert.equal(await page.locator('#comparison .choices button').count(),2)
          for(const key of ['gray','duplex']) {
            await page.locator('.choices button').nth({gray:1,duplex:0}[key]).click()
            assert.equal(await page.locator('#pair video').count(),2)
            assert.equal(await page.locator('#pair video').first().getAttribute('src'),'/'+key+'-mac.mp4')
            assert(await page.evaluate(()=>document.body.scrollWidth<=innerWidth))
          }
          const film=page.locator('.film video')
          assert(await film.evaluate(v=>v.paused && v.controls && !v.autoplay && v.preload==='none'))
          assert.equal(await page.locator('.film a').getAttribute('href'),'/SimplePrint.gif')
          if(width===1280) {
            const play=page.locator('#pair button')
            await play.click()
            await page.waitForFunction(()=>[...document.querySelectorAll('#pair video')].every(v=>v.currentTime>0 && !v.paused),null,{timeout:10000})
            await play.click()
            assert(await page.locator('#pair video').evaluateAll(vs=>vs.every(v=>v.paused)))
            await film.evaluate(async v=>{await v.play();v.pause()})
            assert(await film.evaluate(v=>v.duration>54 && v.videoWidth===1312))
          }
        } else assert.equal(await page.locator('video').count(),0)
        if(path.startsWith('simple')) {
          assert.equal(await page.locator('a.pill').first().getAttribute('href'),'/install?app='+path)
          assert.equal(await page.getByText('Changelog').getAttribute('href'),'/changelog?app='+path)
        }
        if (path.startsWith('simple')) {
          assert.equal(await page.locator('figure').count(),path==='simpleprint'?15:7)
          assert.equal(await page.locator('.demo,output').count(),0)
          assert(await page.evaluate(async()=> {
            const pictures = [...document.querySelectorAll('figure img')]
            for (const img of pictures) img.loading='eager'
            await Promise.all(pictures.map(img=>img.decode()))
            return pictures.every(img=>img.naturalWidth>0 && img.width>120 && img.width<=img.parentElement.clientWidth && img.height<=img.parentElement.clientHeight && img.closest('figure').querySelector('figcaption p').textContent.length>20)
          }))
          const first=page.locator('.window').first()
          await first.focus()
          await page.keyboard.press('Enter')
          const viewer=page.getByRole('dialog')
          assert(await viewer.isVisible())
          assert(await viewer.evaluate(node=>node.scrollWidth<=node.clientWidth))
          await page.keyboard.press('ArrowRight')
          assert.match(await viewer.locator('#position').innerText(),/^2 /)
          await page.keyboard.press('ArrowLeft')
          assert.equal(await viewer.locator('img').getAttribute('alt'),await first.locator('img').getAttribute('alt'))
          await page.keyboard.press('Escape')
          assert(!await viewer.isVisible())
          assert(await first.evaluate(el=>el===document.activeElement))
          await page.evaluate(()=>scrollTo(0,0))
          if(width===1280) { await page.waitForTimeout(750); await page.screenshot({path:"/tmp/"+path+".png"}) }
        }
        if(path.startsWith('install')) assert.equal(await page.locator('h1').innerText(),'Install SimplePrint')
      }
    }
    assert.deepEqual(errors,[])
  } finally { await browser.close() }
})()
