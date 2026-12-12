/* Luma Music: scroll reveals and subtle scroll-linked scale. */
(function(){
  var mq=window.matchMedia;
  if(!mq||mq('(prefers-reduced-motion: reduce)').matches||!('IntersectionObserver' in window))return;
  var main=document.querySelector('main');if(!main)return;
  var vh=window.innerHeight;
  var SEL='.section-head,.showcase__head,.eyebrow,.headline,.statement,.subhead,.lede,.trio__item,.split__notes,.tile,.install-card,.callout,.quote-panel,.spec-table,.accordion,.quiet-list,.offline-panel,.offline-facts,.video-frame,.phone-figure,.newsroom-image,.timeline>*,.closing,.showcase__caption,.footnote,figure,.button-row,.code-block';
  var MEDIA='figure,.video-frame,.phone-figure,.newsroom-image';
  var all=[].slice.call(main.querySelectorAll(SEL)).filter(function(el){
    if(el.closest('.hero'))return false;
    var p=el.parentElement;
    while(p&&p!==main){if(p.classList.contains('lm-pick'))return false;p=p.parentElement;}
    el.classList.add('lm-pick');return true;
  });
  var io=new IntersectionObserver(function(es){es.forEach(function(e){if(e.isIntersecting){e.target.classList.add('is-visible');io.unobserve(e.target);}});},{rootMargin:'0px 0px -8% 0px',threshold:.08});
  var groups=new Map();
  all.forEach(function(el){
    el.classList.remove('lm-pick');
    if(el.getBoundingClientRect().top<vh*.92)return;
    var p=el.parentElement,i=groups.get(p)||0;groups.set(p,i+1);
    el.classList.add('lm-reveal');
    if(el.matches(MEDIA))el.classList.add('lm-reveal--media');
    if(i)el.style.setProperty('--lm-delay',Math.min(i,4)*0.09+'s');
    io.observe(el);
  });
  /* Scroll-linked effects on larger screens only. */
  if(!mq('(min-width: 735px)').matches)return;
  var root=document.documentElement,hero=document.querySelector('.hero'),stage=hero&&hero.querySelector('.hero-stage');
  var zooms=[].slice.call(main.querySelectorAll('.showcase__media,.split__media'));
  zooms.forEach(function(z){z.classList.add('lm-zoom');});
  root.classList.add('lm-scroll');
  var active=new Set(),ticking=false;
  var zio=new IntersectionObserver(function(es){es.forEach(function(e){e.isIntersecting?active.add(e.target):active.delete(e.target);});tick();},{rootMargin:'10% 0px'});
  zooms.forEach(function(z){zio.observe(z);});
  function frame(){
    ticking=false;vh=window.innerHeight;
    if(hero&&stage){var h=hero.offsetHeight||1,p=Math.min(Math.max(window.scrollY/(h*.6),0),1);hero.style.setProperty('--lm-p',p.toFixed(3));}
    active.forEach(function(z){var r=z.getBoundingClientRect(),q=Math.min(Math.max((vh-r.top)/(vh*.75),0),1);z.style.setProperty('--lm-z',(.9+.1*q).toFixed(4));});
  }
  function tick(){if(!ticking){ticking=true;requestAnimationFrame(frame);}}
  window.addEventListener('scroll',tick,{passive:true});
  window.addEventListener('resize',tick,{passive:true});
  tick();
})();
