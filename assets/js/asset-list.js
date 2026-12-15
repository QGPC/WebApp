// The Guild asset list, shared by asset-manager.html and the Reference Library (library-page.js).
// QGPCAssets.list({rows, onEdit, onPrint, tools}) returns {node, update(rows), search(text)}.
// With onEdit / onPrint each row gets those buttons; without them the list is read-only.
// With tools:true the list has Download list (CSV, opens in Excel) and Print list buttons for what is shown.
// Needs qrcode-1.5.1.min.js and assets/css/assets.css.
window.QGPCAssets=(function(){
  var DISPOSITIONS=['In use','In storage','On loan','Needs repair','Sold','Donated','Discarded','Lost'];
  var cache={};
  function el(t,cls,txt){var e=document.createElement(t);if(cls)e.className=cls;if(txt!==undefined)e.textContent=txt;return e;}
  // The stored QR value is a link relative to the site, so it keeps working if the web address changes.
  function qrLink(number){return 'asset-manager.html?asset='+encodeURIComponent(number);}
  function qrImage(code){
    var full=new URL(code,location.href).href;
    if(cache[full])return Promise.resolve(cache[full]);
    return new Promise(function(res,rej){
      var c=document.createElement('canvas');
      QRCode.toCanvas(c,full,{width:300,margin:1},function(e){if(e)rej(e);else{cache[full]=c.toDataURL();res(cache[full]);}});
    });
  }
  // Asset numbers are four digits (0001 to 9999). One physical item has one number and one QR code.
  function pad4(n){n=String(n);while(n.length<4)n='0'+n;return n;}
  function nextNumber(rows){
    var top=0;(rows||[]).forEach(function(a){var t=String(a.asset_number).trim();if(/^\d{1,4}$/.test(t))top=Math.max(top,parseInt(t,10));});
    return pad4(Math.min(top+1,9999));
  }
  function pillClass(d){return ['Sold','Donated','Discarded','Lost'].indexOf(d)>-1?' gray':d==='Needs repair'?' warn':'';}
  function printLabel(a,onError){
    qrImage(a.qr_code).then(function(src){
      var L=document.getElementById('label');
      if(!L){L=el('div');L.id='label';L.setAttribute('aria-hidden','true');document.body.appendChild(L);}
      L.textContent='';
      var im=el('img');im.src=src;im.alt='QR code for asset '+a.asset_number;L.appendChild(im);
      L.appendChild(el('b',null,a.asset_name));L.appendChild(el('span',null,a.asset_number));
      document.body.classList.add('printing');
      var done=function(){document.body.classList.remove('printing');L.textContent='';window.removeEventListener('afterprint',done);};
      window.addEventListener('afterprint',done);
      setTimeout(function(){window.print();},50);
    },function(){if(onError)onError();});
  }
  function today(){var d=new Date(),p=function(n){return (n<10?'0':'')+n;};return d.getFullYear()+'-'+p(d.getMonth()+1)+'-'+p(d.getDate());}
  // Excel-friendly CSV. A cell that starts with = + - or @ gets a leading apostrophe so a spreadsheet never runs it as a formula.
  function cell(v){
    v=String(v==null?'':v);
    if(/^[=+\-@\t\r]/.test(v))v="'"+v;
    return /[",\r\n]/.test(v)?'"'+v.replace(/"/g,'""')+'"':v;
  }
  function csv(rows){
    var out=[['Asset name','Asset number','Current location','Disposition','Note','QR code link']];
    rows.forEach(function(a){out.push([a.asset_name,a.asset_number,a.current_location,a.disposition,a.note,new URL(a.qr_code,location.href).href]);});
    return '\ufeff'+out.map(function(r){return r.map(cell).join(',');}).join('\r\n')+'\r\n';
  }
  function download(rows){
    var blob=new Blob([csv(rows)],{type:'text/csv;charset=utf-8'}),url=URL.createObjectURL(blob),a=el('a');
    a.href=url;a.download='Guild-Assets-'+today()+'.csv';document.body.appendChild(a);a.click();
    setTimeout(function(){document.body.removeChild(a);URL.revokeObjectURL(url);},500);
  }
  function printList(rows,filterText){
    var P=document.getElementById('plist');
    if(!P){P=el('div');P.id='plist';P.setAttribute('aria-hidden','true');document.body.appendChild(P);}
    P.textContent='';
    P.appendChild(el('h1',null,'Guild Assets'));
    P.appendChild(el('p',null,'Quilter\u2019s Guild of Parker County \u00b7 '+today()+' \u00b7 '+rows.length+(rows.length===1?' asset':' assets')+(filterText?' \u00b7 '+filterText:'')));
    var t=el('table'),h=el('tr');
    ['Asset name','Number','Current location','Disposition','Note'].forEach(function(x){h.appendChild(el('th',null,x));});
    var th=el('thead');th.appendChild(h);t.appendChild(th);var tb=el('tbody');
    rows.forEach(function(a){var r=el('tr');[a.asset_name,a.asset_number,a.current_location,a.disposition,a.note].forEach(function(v){r.appendChild(el('td',null,String(v==null?'':v)));});tb.appendChild(r);});
    t.appendChild(tb);P.appendChild(t);
    document.body.classList.add('printing-list');
    var done=function(){document.body.classList.remove('printing-list');P.textContent='';window.removeEventListener('afterprint',done);};
    window.addEventListener('afterprint',done);
    setTimeout(function(){window.print();},50);
  }
  // Asset numbers in natural order (A-2 before A-10).
  function natCmp(a,b){return String(a).localeCompare(String(b),undefined,{numeric:true,sensitivity:'base'});}
  function labelNode(a,src){
    var d=el('div','alb'),im=el('img');im.src=src;im.alt='QR code for asset '+a.asset_number;d.appendChild(im);
    var t=el('div','alb-t');t.appendChild(el('b',null,a.asset_name));t.appendChild(el('span',null,a.asset_number));d.appendChild(t);return d;
  }
  // A sheet of labels: three across, with a dotted cut line. Used for the preview and for printing.
  function labelNodes(list){
    return Promise.all(list.map(function(a){return qrImage(a.qr_code).then(function(src){return labelNode(a,src);});}));
  }
  function labelSheet(list){
    return labelNodes(list).then(function(nodes){
      var g=el('div','alb-grid');nodes.forEach(function(n){g.appendChild(n);});return g;
    });
  }
  // Avery 5160 (30 labels, 3 across by 10 down). start = the label to begin on, 1 to 30, so a part-used sheet can be reused.
  var SHEET=30;
  function printLabels(list,onError,start){
    var skip=Math.max(0,Math.min(SHEET-1,(parseInt(start,10)||1)-1));
    labelNodes(list).then(function(nodes){
      var cells=[],i;
      for(i=0;i<skip;i++)cells.push(el('div','alb alb-blank'));
      cells=cells.concat(nodes);
      var P=document.getElementById('labels');
      if(!P){P=el('div');P.id='labels';P.setAttribute('aria-hidden','true');document.body.appendChild(P);}
      P.textContent='';
      for(i=0;i<cells.length;i+=SHEET){
        var pg=el('div','alb-page');
        cells.slice(i,i+SHEET).forEach(function(n){pg.appendChild(n);});
        P.appendChild(pg);
      }
      document.body.classList.add('printing-labels');
      var done=function(){document.body.classList.remove('printing-labels');P.textContent='';window.removeEventListener('afterprint',done);};
      window.addEventListener('afterprint',done);
      setTimeout(function(){window.print();},100);
    },function(){if(onError)onError();});
  }
  function row(a,o){
    var li=el('li','al-row'),q=el('div','al-qr'),ph=el('div','ph','QR code…');q.appendChild(ph);
    qrImage(a.qr_code).then(function(src){var im=el('img');im.src=src;im.alt='QR code for asset '+a.asset_number;im.width=84;im.height=84;q.replaceChild(im,ph);},
      function(){ph.textContent='No QR';});
    li.appendChild(q);
    var b=el('div','al-body'),h=el('div','al-head');
    h.appendChild(el('h3',null,a.asset_name));h.appendChild(el('span','al-pill',a.asset_number));h.appendChild(el('span','al-pill'+pillClass(a.disposition),a.disposition));
    b.appendChild(h);
    var dl=el('dl','al-facts');
    [['Current location',a.current_location||'Not recorded']].forEach(function(p){
      var d=el('div');d.appendChild(el('dt',null,p[0]));d.appendChild(el('dd',null,p[1]));dl.appendChild(d);});
    b.appendChild(dl);
    if(a.note)b.appendChild(el('p','al-note',a.note));
    if(o.onEdit||o.onPrint){
      var bt=el('div','al-btns');
      if(o.onEdit){var e=el('button','nbtn','Edit');e.type='button';e.setAttribute('aria-label','Edit '+a.asset_name+' ('+a.asset_number+')');e.onclick=function(){o.onEdit(a);};bt.appendChild(e);}
      if(o.onPrint){var p=el('button','nbtn','Print label');p.type='button';p.setAttribute('aria-label','Print label for '+a.asset_name+' ('+a.asset_number+')');p.onclick=function(){o.onPrint(a);};bt.appendChild(p);}
      b.appendChild(bt);
    }
    li.appendChild(b);return li;
  }
  function list(o){
    o=o||{};var rows=o.rows||[];
    var root=el('div','al'),bar=el('div','al-bar');
    var d1=el('div'),l1=el('label','lbl','Search'),q=el('input','field');q.type='search';q.id='al-q';q.placeholder='Name, number, location or note';q.autocomplete='off';l1.htmlFor='al-q';d1.appendChild(l1);d1.appendChild(q);
    var d2=el('div'),l2=el('label','lbl','Disposition'),fd=el('select','field');fd.id='al-d';l2.htmlFor='al-d';
    var o0=el('option',null,'All dispositions');o0.value='';fd.appendChild(o0);
    DISPOSITIONS.forEach(function(x){var p=el('option',null,x);p.value=x;fd.appendChild(p);});
    d2.appendChild(l2);d2.appendChild(fd);bar.appendChild(d1);bar.appendChild(d2);root.appendChild(bar);
    var shownRows=[];
    if(o.tools){
      var tl=el('div','al-btns'),dl=el('button','nbtn','Download list (Excel)'),pl=el('button','nbtn','Print list');dl.type=pl.type='button';
      dl.onclick=function(){download(shownRows);};
      pl.onclick=function(){var f=[];if(q.value.trim())f.push('search \u201c'+q.value.trim()+'\u201d');if(fd.value)f.push(fd.value);printList(shownRows,f.join(', '));};
      tl.appendChild(dl);tl.appendChild(pl);root.appendChild(tl);
    }
    var count=el('p','al-count');count.setAttribute('role','status');root.appendChild(count);
    var none=el('p','al-empty hidden');root.appendChild(none);
    var ul=el('ul','al-rows');root.appendChild(ul);
    function matches(a){
      var t=q.value.trim().toLowerCase(),d=fd.value;
      if(d&&a.disposition!==d)return false;
      if(!t)return true;
      return [a.asset_name,a.asset_number,a.current_location,a.note,a.disposition].join('\n').toLowerCase().indexOf(t)>-1;
    }
    function draw(){
      ul.textContent='';var shown=rows.filter(matches);shownRows=shown;
      shown.forEach(function(a){ul.appendChild(row(a,o));});
      var n=rows.length;
      count.textContent=n===0?'No assets yet':(shown.length===n?n+(n===1?' asset':' assets'):'Showing '+shown.length+' of '+n+' assets');
      if(!n){none.textContent=o.emptyText||'No assets yet.';none.classList.remove('hidden');}
      else if(!shown.length){none.textContent='No assets match. Clear the search or choose All dispositions.';none.classList.remove('hidden');}
      else none.classList.add('hidden');
    }
    q.addEventListener('input',draw);fd.addEventListener('change',draw);draw();
    return {node:root,update:function(r){rows=r||[];draw();},search:function(t){q.value=t||'';draw();}};
  }
  return {natCmp:natCmp,labelSheet:labelSheet,printLabels:printLabels,DISPOSITIONS:DISPOSITIONS,csv:csv,download:download,printList:printList,qrLink:qrLink,qrImage:qrImage,nextNumber:nextNumber,pad4:pad4,printLabel:printLabel,list:list};
})();
