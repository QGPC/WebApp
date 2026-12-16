// The Guild asset list, shared by asset-manager.html and the Reference Library (library-page.js).
// QGPCAssets.list({rows, onEdit, onPrint, tools}) returns {node, update(rows), search(text)}.
// With onEdit / onPrint each row gets those buttons; without them the list is read-only.
// With views:true the list has a Cards / Table switch (remembered in this browser).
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
  // Items with the same asset name are shown once, with their numbers as a range (0001-0010).
  function groupRows(rows){
    var map={},order=[];
    (rows||[]).forEach(function(a){var k=String(a.asset_name).trim();if(!map[k]){map[k]={name:k,items:[]};order.push(map[k]);}map[k].items.push(a);});
    order.forEach(function(g){g.items.sort(function(a,b){return natCmp(a.asset_number,b.asset_number);});});
    order.sort(function(a,b){return natCmp(a.items[0].asset_number,b.items[0].asset_number);});
    return order;
  }
  function rangeText(items){
    var parts=[],i=0,nums=items.map(function(a){return String(a.asset_number).trim();});
    while(i<nums.length){
      var j=i;
      while(j+1<nums.length&&/^\d{4}$/.test(nums[j])&&/^\d{4}$/.test(nums[j+1])&&parseInt(nums[j+1],10)===parseInt(nums[j],10)+1)j++;
      parts.push(j>i?nums[i]+'\u2013'+nums[j]:nums[i]);i=j+1;
    }
    return parts.join(', ');
  }
  function tally(items,key,none){
    var c={},o=[];items.forEach(function(a){var v=String(a[key]||'').trim()||none;if(!c[v]){c[v]=0;o.push(v);}c[v]++;});
    return o.length===1?o[0]:o.map(function(v){return v+' ('+c[v]+')';}).join(', ');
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
    P.appendChild(el('p',null,'Quilter\u2019s Guild of Parker County \u00b7 '+today()+' \u00b7 '+rows.length+(rows.length===1?' item':' items')+(filterText?' \u00b7 '+filterText:'')));
    var t=el('table'),h=el('tr');
    ['Asset name','Numbers','Items','Current location','Disposition','Note'].forEach(function(x){h.appendChild(el('th',null,x));});
    var th=el('thead');th.appendChild(h);t.appendChild(th);var tb=el('tbody');
    groupRows(rows).forEach(function(g){var r=el('tr');
      [g.name,rangeText(g.items),String(g.items.length),tally(g.items,'current_location','Not recorded'),tally(g.items,'disposition',''),g.items.length===1?g.items[0].note:''].forEach(function(v){r.appendChild(el('td',null,String(v==null?'':v)));});tb.appendChild(r);});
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
  function row(a,o,noName){
    var li=el('li','al-row'),q=el('div','al-qr'),ph=el('div','ph','QR code…');q.appendChild(ph);
    qrImage(a.qr_code).then(function(src){var im=el('img');im.src=src;im.alt='QR code for asset '+a.asset_number;im.width=84;im.height=84;q.replaceChild(im,ph);},
      function(){ph.textContent='No QR';});
    li.appendChild(q);
    var b=el('div','al-body'),h=el('div','al-head');
    if(!noName)h.appendChild(el('h3',null,a.asset_name));h.appendChild(el('span','al-pill',a.asset_number));h.appendChild(el('span','al-pill'+pillClass(a.disposition),a.disposition));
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
  function groupRow(g,o,open,toggle){
    var li=el('li','al-row al-group'),b=el('div','al-body'),h=el('div','al-head');
    h.appendChild(el('h3',null,g.name));
    var rg=el('button','al-range',rangeText(g.items));rg.type='button';
    rg.setAttribute('aria-expanded',open?'true':'false');
    rg.setAttribute('aria-label',g.name+', '+g.items.length+' items, numbers '+rangeText(g.items)+(open?'. Hide the items':'. Show each item'));
    rg.onclick=function(){toggle(g.name);};h.appendChild(rg);
    h.appendChild(el('span','al-pill gray',g.items.length+' items'));
    b.appendChild(h);
    var dl=el('dl','al-facts');
    [['Current location',tally(g.items,'current_location','Not recorded')],['Disposition',tally(g.items,'disposition','')]].forEach(function(p){
      var d=el('div');d.appendChild(el('dt',null,p[0]));d.appendChild(el('dd',null,p[1]));dl.appendChild(d);});
    b.appendChild(dl);
    if(open){var ul=el('ul','al-rows al-sub');g.items.forEach(function(a){ul.appendChild(row(a,o,true));});b.appendChild(ul);}
    else b.appendChild(el('p','al-hint','Press the numbers to see each item'+(o.onEdit?' and change it':'')+'.'));
    li.appendChild(b);return li;
  }
  // The search box, with a Scan a label button where the browser can open a camera. A pasted or keyboard-scanned label link (asset-manager.html?asset=0015) turns into its number.
  var scanLoading=null;
  function loadScan(){
    if(window.QGPCScan)return Promise.resolve();
    if(scanLoading)return scanLoading;
    scanLoading=new Promise(function(ok,bad){var sc=document.createElement('script');sc.src='assets/js/asset-scan.js?v=20261215h';sc.onload=ok;sc.onerror=function(){scanLoading=null;bad();};document.head.appendChild(sc);});
    return scanLoading;
  }
  function withScan(q){
    q.addEventListener('input',function(){var m=/[?&]asset=(\d{1,4})(?!\d)/.exec(q.value);if(m)q.value=pad4(m[1]);});
    if(!(navigator.mediaDevices&&navigator.mediaDevices.getUserMedia))return q;
    var row=el('div','al-qrow'),b=el('button','nbtn al-scan','Scan a label');b.type='button';
    b.setAttribute('aria-label','Scan an asset label with the camera');
    b.onclick=function(){loadScan().then(function(){window.QGPCScan.open(function(n){q.value=n;q.dispatchEvent(new Event('input'));q.focus();});},function(){alert('The scanner could not be loaded. Type the number instead.');});};
    row.appendChild(q);row.appendChild(b);return row;
  }
  // A short list for choosing which item to edit: one line per asset name, with the numbers as a range that opens one button per item.
  function picker(o){
    var root=el('div','ap'),q=el('input','field');q.type='search';q.placeholder='Find an asset by name or number';q.autocomplete='off';q.setAttribute('aria-label','Find an asset by name or number');
    root.appendChild(withScan(q));var box=el('div','ap-list');root.appendChild(box);
    var rows=o.rows||[],sel=null,opened={};
    function draw(){
      box.textContent='';var t=q.value.trim().toLowerCase();
      var shown=rows.filter(function(a){return !t||(a.asset_name+'\n'+a.asset_number).toLowerCase().indexOf(t)>-1;});
      if(!shown.length){box.appendChild(el('p','al-hint',rows.length?'Nothing matches.':'No assets yet. Fill in the form to add the first one.'));return;}
      groupRows(shown).forEach(function(g){
        var d=el('div','ap-g'),many=g.items.length>1,open=many&&(opened[g.name]||t||g.items.some(function(a){return a.id===sel;}));
        var h=el('div','ap-h');h.appendChild(el('b',null,g.name));
        if(many){var rg=el('button','al-range',rangeText(g.items));rg.type='button';rg.setAttribute('aria-expanded',open?'true':'false');
          rg.setAttribute('aria-label',g.name+', '+g.items.length+' items, numbers '+rangeText(g.items)+(open?'. Hide the items':'. Show each item'));
          rg.onclick=function(){opened[g.name]=!open;draw();};h.appendChild(rg);h.appendChild(el('span','al-pill gray',g.items.length+' items'));}
        d.appendChild(h);
        if(!many||open){var c=el('div','ap-chips');g.items.forEach(function(a){
          var b=el('button','ap-chip'+(a.id===sel?' on':''),a.asset_number);b.type='button';b.setAttribute('aria-pressed',a.id===sel?'true':'false');
          b.title=(a.current_location||'No location')+' \u00b7 '+a.disposition;b.setAttribute('aria-label','Edit '+g.name+' number '+a.asset_number);
          b.onclick=function(){sel=a.id;draw();o.onPick(a);};c.appendChild(b);});d.appendChild(c);}
        box.appendChild(d);
      });
    }
    q.addEventListener('input',draw);draw();
    return {node:root,update:function(r){rows=r||[];draw();},select:function(id){sel=id||null;draw();}};
  }
  // Table view: one line per asset name, with its numbers, how many there are and where they are.
  function tableOf(groups){
    var w=el('div','al-tablewrap'),t=el('table','al-table'),h=el('tr');
    ['Asset name','Asset number(s)','Quantity','Current location'].forEach(function(x){var c=el('th',null,x);c.scope='col';h.appendChild(c);});
    var th=el('thead');th.appendChild(h);t.appendChild(th);var tb=el('tbody');
    groups.forEach(function(g){var r=el('tr');
      [g.name,rangeText(g.items),String(g.items.length),tally(g.items,'current_location','Not recorded')].forEach(function(v){r.appendChild(el('td',null,v));});tb.appendChild(r);});
    t.appendChild(tb);w.appendChild(t);return w;
  }
  function viewPicker(start,onChange){
    var f=el('fieldset','al-view');f.appendChild(el('legend','lbl','View'));
    var box=el('div','al-seg');
    [['cards','Cards'],['table','Table']].forEach(function(v){
      var l=el('label'),r=el('input');r.type='radio';r.name='al-view';r.value=v[0];r.checked=v[0]===start;
      r.onchange=function(){if(r.checked)onChange(v[0]);};
      l.appendChild(r);l.appendChild(el('span',null,v[1]));box.appendChild(l);});
    f.appendChild(box);return f;
  }
  function list(o){
    o=o||{};var view='cards';
    if(o.views){try{if(localStorage.getItem('qgpc-asset-view')==='table')view='table';}catch(e){}}var rows=o.rows||[];
    var root=el('div','al'),bar=el('div','al-bar');
    var d1=el('div'),l1=el('label','lbl','Search'),q=el('input','field');q.type='search';q.id='al-q';q.placeholder='Name, number, location or note';q.autocomplete='off';l1.htmlFor='al-q';d1.appendChild(l1);d1.appendChild(withScan(q));
    var d2=el('div'),l2=el('label','lbl','Disposition'),fd=el('select','field');fd.id='al-d';l2.htmlFor='al-d';
    var o0=el('option',null,'All dispositions');o0.value='';fd.appendChild(o0);
    DISPOSITIONS.forEach(function(x){var p=el('option',null,x);p.value=x;fd.appendChild(p);});
    d2.appendChild(l2);d2.appendChild(fd);bar.appendChild(d1);bar.appendChild(d2);root.appendChild(bar);
    var shownRows=[],opened={};
    if(o.tools){
      var tl=el('div','al-btns'),dl=el('button','nbtn','Download list (Excel)'),pl=el('button','nbtn','Print list');dl.type=pl.type='button';
      dl.onclick=function(){download(shownRows);};
      pl.onclick=function(){var f=[];if(q.value.trim())f.push('search \u201c'+q.value.trim()+'\u201d');if(fd.value)f.push(fd.value);printList(shownRows,f.join(', '));};
      tl.appendChild(dl);tl.appendChild(pl);root.appendChild(tl);
    }
    var count=el('p','al-count');count.setAttribute('role','status');root.appendChild(count);
    var none=el('p','al-empty hidden');root.appendChild(none);
    var ul=el('ul','al-rows');root.appendChild(ul);
    var tableHold=el('div');root.appendChild(tableHold);
    if(o.views)root.insertBefore(viewPicker(view,function(v){view=v;try{localStorage.setItem('qgpc-asset-view',v);}catch(e){}draw();}),count);
    function matches(a){
      var t=q.value.trim().toLowerCase(),d=fd.value;
      if(d&&a.disposition!==d)return false;
      if(!t)return true;
      return [a.asset_name,a.asset_number,a.current_location,a.note,a.disposition].join('\n').toLowerCase().indexOf(t)>-1;
    }
    function draw(){
      ul.textContent='';tableHold.textContent='';var shown=rows.filter(matches);shownRows=shown;
      var table=view==='table';ul.classList.toggle('hidden',table);
      if(table&&shown.length)tableHold.appendChild(tableOf(groupRows(shown)));
      (table?[]:groupRows(shown)).forEach(function(g){
        if(g.items.length===1)ul.appendChild(row(g.items[0],o));
        else ul.appendChild(groupRow(g,o,!!opened[g.name],function(k){opened[k]=!opened[k];draw();}));
      });
      var n=rows.length;
      var gn=groupRows(shown).length;count.textContent=n===0?'No assets yet':(shown.length===n?n+(n===1?' item':' items'):'Showing '+shown.length+' of '+n+' items')+(shown.length?' in '+gn+(gn===1?' kind':' kinds'):'');
      if(!n){none.textContent=o.emptyText||'No assets yet.';none.classList.remove('hidden');}
      else if(!shown.length){none.textContent='No assets match. Clear the search or choose All dispositions.';none.classList.remove('hidden');}
      else none.classList.add('hidden');
    }
    q.addEventListener('input',draw);fd.addEventListener('change',draw);draw();
    return {node:root,update:function(r){rows=r||[];draw();},search:function(t){q.value=t||'';draw();}};
  }
  return {natCmp:natCmp,labelSheet:labelSheet,printLabels:printLabels,DISPOSITIONS:DISPOSITIONS,csv:csv,download:download,printList:printList,qrLink:qrLink,qrImage:qrImage,nextNumber:nextNumber,pad4:pad4,printLabel:printLabel,list:list,picker:picker,groupRows:groupRows,rangeText:rangeText};
})();
