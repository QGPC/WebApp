// Camera scanner for asset QR labels. QGPCScan.open(onNumber) opens a camera view; when it reads one of our
// labels it closes and calls onNumber('0015'). QGPCScan.supported() says whether this browser can open a camera.
// Uses the browser's BarcodeDetector when it has one, otherwise jsQR (assets/js/jsQR-1.4.0.js, loaded on demand).
window.QGPCScan=(function(){
  function el(t,cls,txt){var e=document.createElement(t);if(cls)e.className=cls;if(txt!==undefined)e.textContent=txt;return e;}
  function supported(){return !!(navigator.mediaDevices&&navigator.mediaDevices.getUserMedia);}
  function pad4(n){n=String(n);while(n.length<4)n='0'+n;return n;}
  // Our labels hold asset-manager.html?asset=0015. A bare number is accepted too.
  function parse(text){
    var m=/[?&]asset=(\d{1,4})(?!\d)/.exec(String(text||''))||/^\s*(\d{1,4})\s*$/.exec(String(text||''));
    return m?pad4(m[1]):null;
  }
  var jsqrLoading=null;
  function loadJsQR(){
    if(window.jsQR)return Promise.resolve();
    if(jsqrLoading)return jsqrLoading;
    jsqrLoading=new Promise(function(ok,bad){
      var s=document.createElement('script');s.src='assets/js/jsQR-1.4.0.js?v=20261215h';
      s.onload=function(){window.jsQR?ok():bad();};s.onerror=function(){jsqrLoading=null;bad();};document.head.appendChild(s);
    });
    return jsqrLoading;
  }
  function open(onNumber){
    if(document.getElementById('scan-box'))return;
    var prevFocus=document.activeElement;
    var back=el('div','scan-back');back.id='scan-box';
    var dlg=el('div','scan-dlg');dlg.setAttribute('role','dialog');dlg.setAttribute('aria-modal','true');dlg.setAttribute('aria-labelledby','scan-h');
    var h=el('h2',null,'Scan an asset label');h.id='scan-h';
    var vid=el('video','scan-vid');vid.setAttribute('playsinline','');vid.muted=true;vid.setAttribute('aria-label','Camera view');
    var msg=el('p','scan-msg','Starting the camera…');msg.setAttribute('role','status');msg.setAttribute('aria-live','polite');
    var cancel=el('button','btn-cancel','Cancel');cancel.type='button';
    dlg.appendChild(h);dlg.appendChild(vid);dlg.appendChild(msg);dlg.appendChild(cancel);back.appendChild(dlg);document.body.appendChild(back);
    var stream=null,alive=true,detector=null,canvas=document.createElement('canvas'),ctx=canvas.getContext('2d',{willReadFrequently:true}),last=0,badShown=0;
    function close(){
      alive=false;document.removeEventListener('keydown',key,true);
      if(stream)stream.getTracks().forEach(function(t){t.stop();});
      vid.srcObject=null;back.remove();if(prevFocus&&prevFocus.focus)try{prevFocus.focus();}catch(e){}
    }
    function key(e){if(e.key==='Escape'){e.preventDefault();close();}}
    document.addEventListener('keydown',key,true);
    cancel.onclick=close;back.addEventListener('click',function(e){if(e.target===back)close();});
    cancel.focus();
    function got(text){
      var n=parse(text);
      if(n){close();onNumber(n);return true;}
      msg.textContent='That code is not one of the Guild’s asset labels. Try another label.';badShown=Date.now();return false;
    }
    function fail(t){msg.textContent=t;msg.className='scan-msg err';}
    function tick(){
      if(!alive)return;
      var now=Date.now();
      if(now-last<140||vid.readyState<2){requestAnimationFrame(tick);return;}
      last=now;
      var p;
      if(detector){p=detector.detect(vid).then(function(r){if(r&&r.length)got(r[0].rawValue);},function(){detector=null;});}
      else{
        p=Promise.resolve();
        var w=vid.videoWidth,hh=vid.videoHeight;
        if(w&&hh&&window.jsQR){
          var sc=Math.min(1,640/w);canvas.width=Math.round(w*sc);canvas.height=Math.round(hh*sc);
          ctx.drawImage(vid,0,0,canvas.width,canvas.height);
          var img=ctx.getImageData(0,0,canvas.width,canvas.height),r=window.jsQR(img.data,img.width,img.height,{inversionAttempts:'dontInvert'});
          if(r&&r.data)got(r.data);
        }
      }
      p.then(function(){
        if(alive&&badShown&&Date.now()-badShown>3000){badShown=0;msg.textContent='Point the camera at the QR code on the label.';}
        if(alive)requestAnimationFrame(tick);
      });
    }
    var cam=navigator.mediaDevices.getUserMedia({video:{facingMode:{ideal:'environment'}},audio:false});
    cam.then(function(s){
      if(!alive){s.getTracks().forEach(function(t){t.stop();});return;}
      stream=s;vid.srcObject=s;
      if(window.BarcodeDetector){try{detector=new window.BarcodeDetector({formats:['qr_code']});}catch(e){detector=null;}}
      var ready=detector?Promise.resolve():loadJsQR();
      return ready.then(function(){return vid.play();}).then(function(){
        msg.textContent='Point the camera at the QR code on the label.';requestAnimationFrame(tick);
      },function(){fail('The scanner could not be loaded. Type the number instead.');});
    },function(e){
      fail(e&&e.name==='NotAllowedError'?'The camera is blocked. Allow this site to use the camera in your browser settings, or type the number instead.':'No camera could be opened. Type the number instead.');
    });
  }
  return {open:open,supported:supported,parse:parse};
})();
