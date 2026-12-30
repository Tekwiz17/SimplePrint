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
          assert.equal(await page.locator('.shot img').count(),2)
          assert(await page.evaluate(()=>[...document.images].every(i=>i.naturalWidth>0)))
          if(!path) {
            await page.waitForTimeout(750)
            await page.screenshot({path:'/tmp/'+width+'.png',fullPage:true})
          }
        }
        if(path.startsWith('simple')) {
          assert.equal(await page.locator('a.pill').getAttribute('href'),'/install?app='+path)
          assert.equal(await page.getByText('Changelog').getAttribute('href'),'/changelog?app='+path)
        }
        if(path==='simpleprint') {
          await page.getByText('Two-sided').click()
          assert.match(await page.locator('output').innerText(),/4 sheets/)
        }
        if(path==='simplescan') {
          for(const x of ['Scan page','Crop','Rotate','Add page']) await page.getByText(x,{exact:true}).click({timeout:5500})
          assert.match(await page.locator('output').innerText(),/1 page added/)
          await page.getByText("Scan another page",{exact:true}).click()
          assert.equal(await page.locator(".sheet img").getAttribute("src"),"/flora.svg")
          await page.getByText("Reset ↻",{exact:true}).click()
          assert.equal(await page.locator("output").innerText(),"Ready to scan")
        }
        if(path.startsWith('install')) assert.equal(await page.locator('h1').innerText(),'Install SimplePrint')
      }
    }
    assert.deepEqual(errors,[])
  } finally { await browser.close() }
})()
