// Render the checked-in XeroGram vector mark. Run locally with node and librsvg.
import { readFileSync, mkdirSync } from 'node:fs'
import { execFileSync } from 'node:child_process'
import { fileURLToPath } from 'node:url'
process.chdir(fileURLToPath(new URL('../assets/', import.meta.url)))
const mark = readFileSync('XeroGramLogo.svg','utf8').match(/<g .*<\/g>/s)[0]
const palette = {
    New2: ['13ead4','0055ce'], New1: ['ff9042','ff4e70','7628b6'],
    BlackIcon: ['454958','080913','ea4738'],
    BlueClassicIcon: ['85e8ff','168eca'], BlackClassicIcon: ['6e7890','141a31'],
    BlueFilledIcon: ['eefaff','92d7ff','1a79f3'], BlackFilledIcon: ['ffffff','b7c5e1','18223c'],
    WhiteFilledIcon: ['ffecdc','ffffff','ef442f'],
    Premium: ['68dfff','704df3','d742d2'], PremiumTurbo: ['ffbe26','ff311d','a50045'],
    PremiumBlack: ['171717','000000']
}
const render = (name, body, size) => execFileSync('rsvg-convert',['-w',String(size),'-h',String(size),'-o',name+'.png'],
    {input:'<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 100 100">'+body+'</svg>'})
mkdirSync('variants',{recursive:true})
for (const [name,colors] of Object.entries(palette)) {
    const filled = name.includes('Filled')
    const ink = filled ? colors.pop() : 'ffffff'
    const stops = colors.map((c,i)=> '<stop offset="'+i/(colors.length-1)+'" stop-color="#'+c+'"/>').join('')
    const sparkle = '<path fill="white" d="M81 7 Q82 16 91 17 Q82 18 81 27 Q80 18 71 17 Q80 16 81 7 M16 71 Q17 77 22 78 Q17 79 16 85 Q15 79 10 78 Q15 77 16 71"/>'
    const effect = name==='PremiumTurbo' ? '<path stroke="white" stroke-width="2.6" stroke-linecap="round" opacity=".8" d="M7 47l16 -4 M3 55l20 -5 M10 61l15 -4"/>' :
        name==='Premium' ? sparkle : name.includes('Classic') ? '<circle cx="50" cy="50" r="44" stroke="white" opacity=".55" fill="none"/>' : ''
    render('variants/'+name,'<defs><linearGradient id="bg" x2="35%" y2="100%">'+stops+'</linearGradient></defs><rect width="100" height="100" fill="url(#bg)"/>'+effect+mark.replace('fill="white"','fill="#'+ink+'"'),1024)
}
render('XGCrystal',`<defs>
<linearGradient id="blue" x2="12%" y2="95%"><stop stop-color="#dfffff"/><stop offset=".39" stop-color="#54ccff"/><stop offset="1" stop-color="#1643ff"/></linearGradient>
<linearGradient id="light" x2="75%" y2="100%"><stop stop-color="white"/><stop offset="1" stop-color="#81dfff"/></linearGradient></defs>
<path fill="url(#blue)" stroke="#bceaff" stroke-width="2" stroke-linejoin="round" d="M5 42L24 15H76L95 42L50 87Z"/>
<path fill="#0673ec" d="M5 42H30L50 87Z M70 42H95L50 87Z"/>
<path fill="#459bff" d="M5 42L24 15L30 42Z M70 42L76 15L95 42Z"/>
<path fill="url(#light)" d="M24 15H76L70 42H30Z"/>
<path fill="#f3ffff" d="M30 42L50 15L70 42Z" opacity=".6"/>
<path fill="#99edff" d="M30 42L50 87L42 42Z M76 15L70 42L85 42Z" opacity=".6"/>
<path fill="white" d="M66 21Q67 39 85 40Q67 41 66 60Q65 41 47 40Q65 39 66 21Z"/>`,288)
render('XGDomain',mark.replace('translate(18 18) scale(.64)','translate(4 4) scale(.88)')+
    '<circle cx="80" cy="80" r="18" stroke="white" stroke-width="2" fill="#0098ed"/><path stroke="white" stroke-width="2" stroke-linejoin="round" fill="none" d="M71 74H89L80 89Z M80 74V89"/>',288)
