// Shared code for the auction pages. Requires auth.js and shell.js first.
// QGPCAuction.start({role:'quilt'|'bidder'|'manager'|null}, function(A){...})
//   role null = any auction volunteer. The Auction Chair, Administrators and Superuser may open every page.
// The database enforces the same rules; this only decides what to show.
(function(){
  var $=function(i){return document.getElementById(i)};
  function el(tag,cls,text){var e=document.createElement(tag);if(cls)e.className=cls;if(text!=null)e.textContent=text;return e;}
  function btn(text,cls,fn){var b=el('button','nbtn'+(cls?' '+cls:''),text);b.type='button';if(fn)b.onclick=fn;return b;}
  function show(i,on){$(i).classList.toggle('hidden',!on);}
  function say(t,bad){var n=$('status');n.textContent=t;n.className='msg '+(bad?'err':'ok');n.style.margin='0';n.scrollIntoView({behavior:'smooth',block:'nearest'});}
  function param(k){var m=location.search.match(new RegExp('[?&]'+k+'=([^&]*)'));return m?decodeURIComponent(m[1]):null;}

  function start(opts,ready){
    QGPCShell.start({},function(ctx){
      var sb=QGPC.sb;
      function fail(){if($('loading'))$('loading').classList.add('hidden');say('This page could not be loaded. Please refresh.',true);}
      var mgr=ctx.isAdmin||ctx.has('auction_chair');
      Promise.all([sb.rpc('auction_my_roles'),sb.from('auction_events').select('year,data_locked').order('year',{ascending:false})]).then(function(res){
        if(res[0].error||res[1].error)return fail();
        var roles=res[0].data||[],years=res[1].data||[];
        var ok=mgr||(opts.role!=='manager'&&(opts.role?roles.indexOf(opts.role)>-1:roles.length>0));
        if(!ok){location.href='home.html';return;}
        if(!years.length)return fail();
        var asked=+param('year'),pick=years.filter(function(y){return y.year===asked;})[0]||years[0];
        var A={ctx:ctx,sb:sb,mgr:mgr,roles:roles,year:pick.year,latest:years[0].year,past:pick.year!==years[0].year,locked:!!pick.data_locked};
        A.canWrite=!A.past&&!A.locked;
        A.canAdd=!A.past;   // bidders may still be added while bidding is open
        A.q=A.past?'?year='+A.year:'';
        var ys=$('year');years.forEach(function(y){var o=el('option',null,y.year);o.value=y.year;ys.appendChild(o);});
        ys.value=A.year;ys.disabled=false;
        ys.onchange=function(){location.href=location.pathname.split('/').pop()+'?year='+ys.value;};
        if($('eyebrow'))$('eyebrow').textContent=A.past?'Auction (view only)':'Auction';
        Array.prototype.forEach.call(document.querySelectorAll('a[data-year]'),function(a){a.href=a.getAttribute('href')+A.q;});
        if($('locknote')){var t=A.past?'This is an earlier auction. It can be viewed but not changed.':A.locked?'Bidding is open. Quilts and bidders cannot be changed until the Auction Chair closes bidding.':'';
          $('locknote').textContent=t;show('locknote',!!t);}
        ready(A);
      }).catch(fail);
    });
  }

  // ---------- QR codes ----------
  function qrData(value,size){
    return new Promise(function(res,rej){var c=document.createElement('canvas');QRCode.toCanvas(c,String(value),{width:size,margin:1},function(e){if(e)rej(e);else res(c.toDataURL());});});
  }
  function printNodes(nodes){
    var a=$('printarea');if(a)a.remove();
    a=el('div');a.id='printarea';nodes.forEach(function(n){a.appendChild(n);});document.body.appendChild(a);
    var imgs=Array.prototype.slice.call(a.querySelectorAll('img'));
    return Promise.all(imgs.map(function(i){return i.decode?i.decode().catch(function(){}):null;})).then(function(){
      document.body.classList.add('printing');
      window.addEventListener('afterprint',function done(){window.removeEventListener('afterprint',done);document.body.classList.remove('printing');});
      window.print();
    });
  }
  function overlay(title){
    var o=el('div','abox'),box=el('div');o.setAttribute('role','dialog');o.setAttribute('aria-modal','true');o.setAttribute('aria-label',title);
    box.appendChild(el('b',null,title));o.appendChild(box);document.body.appendChild(o);
    return {el:o,box:box};
  }
  function showQR(title,value,caption){
    qrData(value,600).then(function(url){
      var d=overlay(title),im=el('img');im.src=url;im.alt='QR code for '+value;im.style.width='240px';
      d.box.appendChild(im);d.box.appendChild(el('p','sub',caption));
      var row=el('div','btns');
      row.appendChild(btn('Print','solid',function(){
        var t=el('div','qtag'),i=el('img');i.src=url;i.alt='';t.appendChild(el('b',null,title));t.appendChild(i);t.appendChild(el('span',null,caption));printNodes([t]);
      }));
      var c=btn('Close','',function(){d.el.remove();});row.appendChild(c);d.box.appendChild(row);c.focus();
    });
  }
  // camera scanner: calls onCode(text) for each code read; return true from onCode to close
  function scan(title,onCode){
    var d=overlay(title),v=el('video'),msg=el('p','sub','Point the camera at the QR code.'),stream=null,done=false;
    v.setAttribute('playsinline','');v.muted=true;d.box.appendChild(v);d.box.appendChild(msg);
    function close(){done=true;if(stream)stream.getTracks().forEach(function(t){t.stop();});d.el.remove();}
    d.box.appendChild(btn('Cancel','',close));
    var detector=null;try{if(window.BarcodeDetector)detector=new BarcodeDetector({formats:['qr_code']});}catch(e){}
    var cv=document.createElement('canvas'),cx=cv.getContext('2d',{willReadFrequently:true}),last='',lastAt=0;
    function read(){
      if(detector)return detector.detect(v).then(function(r){return r.length?r[0].rawValue:'';});
      cv.width=v.videoWidth;cv.height=v.videoHeight;if(!cv.width)return Promise.resolve('');
      cx.drawImage(v,0,0);var i=cx.getImageData(0,0,cv.width,cv.height);
      var c=window.jsQR&&jsQR(i.data,i.width,i.height,{inversionAttempts:'dontInvert'});return Promise.resolve(c?c.data:'');
    }
    function tick(){
      if(done)return;
      (v.readyState>=2?read():Promise.resolve('')).catch(function(){return '';}).then(function(text){
        if(done)return;
        if(text&&(text!==last||Date.now()-lastAt>2500)){
          last=text;lastAt=Date.now();
          return Promise.resolve(onCode(text,function(m){msg.textContent=m;})).then(function(ok){if(ok)close();else requestAnimationFrame(tick);});
        }
        requestAnimationFrame(tick);
      });
    }
    var media=navigator.mediaDevices&&navigator.mediaDevices.getUserMedia;
    (media?navigator.mediaDevices.getUserMedia({video:{facingMode:{ideal:'environment'}}}):Promise.reject()).then(function(s){
      if(done){s.getTracks().forEach(function(t){t.stop();});return;}
      stream=s;v.srcObject=s;return v.play().then(tick);
    }).catch(function(){msg.textContent='The camera is not available. Close this and type the number instead.';});
  }

  window.QGPCAuction={start:start,el:el,btn:btn,show:show,say:say,param:param,qrData:qrData,printNodes:printNodes,showQR:showQR,scan:scan};
})();
