// Reads an Excel (.xlsx) file of Guild assets and turns it into rows ready for the assets table.
// Used by asset-import.html (Superuser only). Needs zip-2.25.0.min.js to open the file.
// QGPCAssetImport.readXlsx(file) -> Promise of rows (arrays of cell text; index 0 is sheet row 1)
// QGPCAssetImport.interpret(rows)  -> {ready, skipped, found, ignored, error}
window.QGPCAssetImport=(function(){
  var DISPOSITIONS=['In use','In storage','On loan','Needs repair','Sold','Donated','Discarded','Lost'];
  var COLS=[
    {k:'asset_name',label:'Asset name',req:1,help:'What it is, such as 10-foot Show Poles. Items with the same name are shown together.',alias:['assetname','name','item','itemname','description']},
    {k:'asset_number',label:'Asset number',req:1,help:'Four digits, such as 0015. One row can hold several numbers: 0011-0021, or a list such as 0003, 0007, 0012-0015. Each number is one item.',alias:['assetnumber','number','assetno','assetnum','no','tag','assettag','id']},
    {k:'current_location',label:'Current location',req:0,help:'Where it is now. Blank is fine.',alias:['currentlocation','location','where','storedat']},
    {k:'disposition',label:'Disposition',req:0,help:'One of: '+DISPOSITIONS.join(', ')+'. Blank means In use.',alias:['disposition','status','condition']},
    {k:'note',label:'Note',req:0,help:'Anything else worth knowing.',alias:['note','notes','comment','comments','remarks']}
  ];
  function norm(s){return String(s==null?'':s).toLowerCase().replace(/[^a-z0-9]/g,'');}
  function pad4(n){n=String(n);while(n.length<4)n='0'+n;return n;}
  // "0003, 0007, 0012-0015" -> {nums:[...]} or {error}
  function parseNumbers(text){
    var toks=String(text).split(/[\s,;]+/).filter(Boolean),out=[],seen={};
    if(!toks.length)return {nums:[]};
    for(var i=0;i<toks.length;i++){
      var m=/^(\d{1,4})(?:[-–—](\d{1,4}))?$/.exec(toks[i]);
      if(!m)return {error:'“'+toks[i]+'” is not a four-digit number or a range such as 0011-0021'};
      var lo=parseInt(m[1],10),hi=m[2]?parseInt(m[2],10):lo;
      if(lo<1||hi<1)return {error:'asset numbers start at 0001'};
      if(hi<lo)return {error:'the range '+toks[i]+' runs backwards'};
      if(out.length+(hi-lo+1)>500)return {error:'a single row can hold at most 500 numbers'};
      for(var n=lo;n<=hi;n++){var s=pad4(n);if(!seen[s]){seen[s]=1;out.push(s);}}
    }
    return {nums:out};
  }
  function colIndex(ref){var m=/^([A-Z]+)/i.exec(ref||'');if(!m)return -1;var s=m[1].toUpperCase(),n=0;for(var i=0;i<s.length;i++)n=n*26+(s.charCodeAt(i)-64);return n-1;}
  function textOf(node){var t=node.getElementsByTagNameNS('*','t'),s='';for(var i=0;i<t.length;i++){if(t[i].parentNode.localName==='rPh')continue;s+=t[i].textContent;}return s;}
  function xml(text){var d=new DOMParser().parseFromString(text,'application/xml');if(d.getElementsByTagName('parsererror').length)throw new Error('xml');return d;}
  function readXlsx(file){
    if(window.zip&&zip.configure)zip.configure({useWebWorkers:false});
    var reader=new zip.ZipReader(new zip.BlobReader(file)),files={};
    function get(name){var e=files[name];return e?e.getData(new zip.TextWriter()):Promise.resolve(null);}
    return reader.getEntries().then(function(es){
      es.forEach(function(e){files[e.filename]=e;});
      if(!files['xl/workbook.xml'])throw new Error('notxlsx');
      return Promise.all([get('xl/workbook.xml'),get('xl/_rels/workbook.xml.rels'),get('xl/sharedStrings.xml')]);
    }).then(function(p){
      var path=null;
      try{
        var wb=xml(p[0]),sh=wb.getElementsByTagNameNS('*','sheet')[0],rid=sh&&sh.getAttributeNS('http://schemas.openxmlformats.org/officeDocument/2006/relationships','id');
        if(rid&&p[1]){var rels=xml(p[1]).getElementsByTagNameNS('*','Relationship');
          for(var i=0;i<rels.length;i++)if(rels[i].getAttribute('Id')===rid){var t=rels[i].getAttribute('Target');path=t.charAt(0)==='/'?t.slice(1):'xl/'+t.replace(/^\.\//,'');}}
      }catch(e){}
      if(!path||!files[path]){path=Object.keys(files).filter(function(n){return /^xl\/worksheets\/sheet\d+\.xml$/.test(n);}).sort()[0];}
      if(!path)throw new Error('nosheet');
      var shared=[];
      if(p[2]){var si=xml(p[2]).getElementsByTagNameNS('*','si');for(var j=0;j<si.length;j++)shared.push(textOf(si[j]));}
      return get(path).then(function(sx){
        var doc=xml(sx),cells=doc.getElementsByTagNameNS('*','c'),rows=[],maxRow=0;
        for(var i=0;i<cells.length&&i<400000;i++){
          var c=cells[i],ref=c.getAttribute('r'),ci=colIndex(ref),rn=parseInt((/(\d+)$/.exec(ref||'')||[])[1],10);
          if(ci<0||!rn||rn>20000)continue;
          var t=c.getAttribute('t'),v=c.getElementsByTagNameNS('*','v')[0],val='';
          if(t==='s'){val=v?(shared[parseInt(v.textContent,10)]||''):'';}
          else if(t==='inlineStr'){var is=c.getElementsByTagNameNS('*','is')[0];val=is?textOf(is):'';}
          else if(t==='e'){val='';}
          else if(v){val=v.textContent;if(!t||t==='n'){var f=Number(val);if(isFinite(f)&&val.trim()!==''&&Math.floor(f)===f)val=String(f);}}
          while(rows.length<rn)rows.push([]);
          rows[rn-1][ci]=val;if(rn>maxRow)maxRow=rn;
        }
        return rows;
      });
    }).then(function(r){reader.close();return r;},function(e){try{reader.close();}catch(x){}throw e;});
  }
  // rows: array of arrays from readXlsx. The first row with anything in it is the header.
  function interpret(rows){
    var h=-1,i;
    for(i=0;i<rows.length;i++){if((rows[i]||[]).some(function(c){return String(c==null?'':c).trim()!=='';})){h=i;break;}}
    if(h<0)return {error:'The first sheet is empty.'};
    var found={},ignored=[];
    (rows[h]||[]).forEach(function(c,ix){
      var n=norm(c);if(!n)return;
      var hit=COLS.filter(function(k){return k.alias.indexOf(n)>-1&&found[k.k]===undefined;})[0];
      if(hit)found[hit.k]=ix;else ignored.push(String(c).trim());
    });
    var missing=COLS.filter(function(k){return k.req&&found[k.k]===undefined;}).map(function(k){return k.label;});
    if(missing.length)return {error:'The first row must have these column headings: '+missing.join(' and ')+'. Use the template.',found:found,ignored:ignored};
    var ready=[],skipped=[],seen={},total=0;
    function cell(r,k){var ix=found[k];return ix===undefined?'':String(r[ix]==null?'':r[ix]).trim();}
    for(i=h+1;i<rows.length;i++){
      var r=rows[i]||[];
      if(!r.some(function(c){return String(c==null?'':c).trim()!=='';}))continue;
      total++;
      var rn=i+1,name=cell(r,'asset_name'),num=cell(r,'asset_number'),loc=cell(r,'current_location'),disp=cell(r,'disposition'),note=cell(r,'note');
      function skip(why){skipped.push({row:rn,name:name||'(no name)',why:why});}
      if(!name){skip('No asset name.');continue;}
      if(name.length>120){skip('The asset name is longer than 120 characters.');continue;}
      if(!num){skip('No asset number.');continue;}
      if(loc.length>160){skip('The location is longer than 160 characters.');continue;}
      if(note.length>1000){skip('The note is longer than 1000 characters.');continue;}
      var d='In use';
      if(disp){var m=DISPOSITIONS.filter(function(x){return x.toLowerCase()===disp.toLowerCase();})[0];if(!m){skip('Disposition “'+disp+'” is not one of: '+DISPOSITIONS.join(', ')+'.');continue;}d=m;}
      var pn=parseNumbers(num);
      if(pn.error){skip('Asset number: '+pn.error+'. (If Excel turned it into a date, format the column as Text and type it again.)');continue;}
      if(!pn.nums.length){skip('No asset number.');continue;}
      var dup=pn.nums.filter(function(n){return seen[n]!==undefined;});
      if(dup.length){skip('Number '+dup[0]+' is already used by row '+seen[dup[0]]+' of this file.');continue;}
      pn.nums.forEach(function(n){seen[n]=rn;ready.push({row:rn,asset_name:name,asset_number:n,current_location:loc,disposition:d,note:note});});
    }
    return {ready:ready,skipped:skipped,found:found,ignored:ignored,total:total};
  }
  return {COLS:COLS,DISPOSITIONS:DISPOSITIONS,readXlsx:readXlsx,interpret:interpret,parseNumbers:parseNumbers,pad4:pad4};
})();
