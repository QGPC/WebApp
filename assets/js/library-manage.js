// library-manage.html: the Librarian's page. Add one document, add many, categories and types.
(function(){
  var L=QGPCLib,el=L.el,sb=QGPC.sb,$=function(i){return document.getElementById(i);};
  var C=null,M=null,busy=false,rows=[],imported=[];
  function say(t,bad){var n=$('status');n.textContent=t||'';n.className='msg '+(bad?'err':'ok')+(t?'':' hidden');if(t&&bad)n.scrollIntoView({block:'nearest'});}
  function btn(text,cls,fn){var b=el('button',cls,text);b.type='button';b.onclick=fn;return b;}
  function lab(text,node,form){var l=el('label',null,text);l.appendChild(node);form.appendChild(l);return node;}
  function opt(sel,v,t){var o=el('option',null,t);o.value=v;sel.appendChild(o);}
  function addable(catId){return M.types.filter(function(t){return t.category_id===+catId&&!t.live_source;});}
  function needs(catId,typeId){var c=L.cat(M,+catId),t=L.type(M,+typeId);return !!(c&&t&&c.keeps_versions&&t.needs_approval);}
  function catSelect(){var s=el('select','field');M.cats.forEach(function(c){opt(s,c.id,c.name);});return s;}
  function typeSelect(catSel){var s=el('select','field');function fill(){s.textContent='';addable(catSel.value).forEach(function(t){opt(s,t.id,t.name);});}catSel.addEventListener('change',fill);fill();return s;}
  function audSelect(catSel){var s=el('select','field');Object.keys(L.AUD).forEach(function(k){opt(s,k,L.AUD[k]);});function set(){var c=L.cat(M,+catSel.value);if(c)s.value=c.default_audience;}catSel.addEventListener('change',set);set();return s;}
  function modeBox(catSel,typeSel,form){
    var fs=el('fieldset','bchoice');fs.appendChild(el('legend',null,'Add as'));
    [['draft','A draft for review'],['approved_before','Already approved (before the library)']].forEach(function(x,i){var l=el('label','check'),r=el('input');r.type='radio';r.name='mode'+form.id;r.value=x[0];if(!i)r.checked=true;l.appendChild(r);l.appendChild(document.createTextNode(' '+x[1]));fs.appendChild(l);});
    function show(){fs.style.display=needs(catSel.value,typeSel.value)?'':'none';}
    catSel.addEventListener('change',show);typeSel.addEventListener('change',show);show();form.appendChild(fs);
    return function(){return fs.style.display==='none'?'draft':form.querySelector('input[name="mode'+form.id+'"]:checked').value;};
  }
  function reload(){return L.load(C).then(function(m){M=m;draw();});}
  function topicList(s){return s.split(',').map(function(x){return x.trim();}).filter(Boolean).slice(0,12);}

  // ---- one document ----
  function addOne(box){
    var f=el('form','bform');f.id='f1';f.onsubmit=function(e){e.preventDefault();};f.appendChild(el('h2',null,'Add a document'));
    var cs=lab('Category',catSelect(),f),ty=lab('Type',typeSelect(cs),f);
    var ti=lab('Title',el('input','field'),f);ti.maxLength=150;
    var de=lab('Description (optional)',el('textarea','field'),f);de.maxLength=1000;de.style.minHeight='70px';
    var tp=lab('Topics, separated by commas (optional)',el('input','field'),f);
    var au=lab('Who can see it',audSelect(cs),f);
    var yr=lab('Year (optional)',el('input','field'),f);yr.type='number';yr.min=1900;yr.max=2200;
    var fi=lab('File (PDF or picture)',el('input','field'),f);fi.type='file';fi.accept='.pdf,.jpg,.jpeg,.png';
    f.appendChild(el('p','sub','PDF, JPG or PNG only, up to 25 MB. In Word, Excel or PowerPoint use Save As and choose PDF. For a slide show choose “Minimum size (publishing online)”.'));
    var mode=modeBox(cs,ty,f);
    var r=el('div','saverow'),go=btn('Add the document','btn-save',function(){
      if(busy)return;var file=fi.files&&fi.files[0];
      if(!ti.value.trim()){say('A title is needed.',true);return;}
      if(!ty.value){say('Choose a type.',true);return;}
      if(!file){say('Choose a file.',true);return;}
      if(!L.okFile(file.name)){say('Only PDF and picture (JPG, PNG) files can be added. Save it as a PDF first.',true);return;}
      if(file.size>L.MAX){say('That file is over 25 MB. Please make it smaller.',true);return;}
      busy=true;go.disabled=true;say('');
      Promise.resolve(sb.from('lib_documents').insert({category_id:+cs.value,type_id:+ty.value,title:ti.value.trim(),description:de.value.trim(),topics:topicList(tp.value),audience:au.value,doc_year:yr.value?+yr.value:null}).select('id')).then(function(d){
        if(d.error||!d.data||!d.data.length)throw d.error||new Error('That did not save.');
        var id=d.data[0].id;
        return L.addFile(id,file,'','',mode()).then(function(){return id;},function(e){return Promise.resolve(sb.from('lib_documents').delete().eq('id',id)).then(function(){throw e;});});
      }).then(function(id){busy=false;say('Added. '+(needs(cs.value,ty.value)&&mode()==='draft'?'It is a draft until it is approved.':''));location.href='library.html#doc/'+encodeURIComponent(id);},
        function(e){busy=false;go.disabled=false;say(L.errText(e),true);});
    });
    r.appendChild(go);f.appendChild(r);box.appendChild(f);
  }

  // ---- many documents ----
  var MIN=/minutes|treasurer|financial|finance report/i;
  function guess(name){
    var base=name.replace(/\.[^.]*$/,''),y=/(?:^|[^0-9])((?:19|20)\d{2})(?![0-9])/.exec(base);
    var title=base.replace(/[_-]+/g,' ').replace(/\s+/g,' ').trim();
    return {title:title,year:y?+y[1]:null};
  }
  function addMany(box){
    var f=el('form','bform');f.id='f2';f.onsubmit=function(e){e.preventDefault();};f.appendChild(el('h2',null,'Add many documents at once'));
    f.appendChild(el('p','sub','For the first set-up. Only PDFs and pictures are accepted, and files over 25 MB are flagged. Nothing is saved until you press Add. Minutes and financial reports are added in the Board section.'));
    var cs=lab('Category',catSelect(),f),ty=lab('Usual type',typeSelect(cs),f),au=lab('Who can see them',audSelect(cs),f);
    var mode=modeBox(cs,ty,f);
    var fi=lab('Files',el('input','field'),f);fi.type='file';fi.multiple=true;fi.id='bfiles';fi.accept='.pdf,.jpg,.jpeg,.png';
    var list=el('div');list.id='blist';f.appendChild(list);
    var res=el('p','sub');res.id='bres';f.appendChild(res);
    function flag(r){
      var c=L.cat(M,+cs.value);
      if(!L.okFile(r.file.name))return 'Only PDF and pictures: save it as a PDF first';
      if(r.file.size>L.MAX)return 'Over 25 MB: make it smaller or leave it out';
      if(M.vers.some(function(v){return v.file_name===r.file.name;})||rows.some(function(o){return o!==r&&o.file.name===r.file.name&&o.i<r.i;}))return 'Already in the library: skipped';
      if(c&&c.name==='Operations'&&MIN.test(r.file.name))return 'Minutes and financial reports are added in the Board section';
      if(c&&c.keeps_versions&&!r.year)return 'Needs a year';
      return '';
    }
    function drawList(){
      list.textContent='';if(!rows.length)return;
      var t=el('table','lrows'),h=el('tr');['File','Title','Year','Earlier version of','Ready?'].forEach(function(x){h.appendChild(el('th',null,x));});t.appendChild(h);
      rows.forEach(function(r){
        var tr=el('tr');tr.appendChild(el('td',null,r.file.name+' ('+L.mb(r.file.size)+')'));
        var tt=el('td'),ti=el('input','field');ti.value=r.title;ti.setAttribute('aria-label','Title for '+r.file.name);ti.onchange=function(){r.title=ti.value;};tt.appendChild(ti);tr.appendChild(tt);
        var yt=el('td'),yi=el('input','field');yi.type='number';yi.style.width='90px';yi.value=r.year||'';yi.setAttribute('aria-label','Year for '+r.file.name);yi.onchange=function(){r.year=yi.value?+yi.value:null;r.msg=flag(r);drawList();};yt.appendChild(yi);tr.appendChild(yt);
        var et=el('td'),es=el('select','field');es.setAttribute('aria-label','Earlier version of, for '+r.file.name);opt(es,'','Its own document');
        M.docs.filter(function(d){return d.category_id===+cs.value&&(L.cat(M,d.category_id)||{}).keeps_versions;}).forEach(function(d){opt(es,d.id,d.title);});
        es.value=r.earlier||'';es.onchange=function(){r.earlier=es.value;};et.appendChild(es);tr.appendChild(et);
        r.msg=r.state||flag(r);var st=el('td',r.msg?(r.state==='Added'?'lgood':'lbad'):'lgood',r.msg||'✓ Ready');tr.appendChild(st);t.appendChild(tr);
      });
      list.appendChild(t);
      var ok=rows.filter(function(r){return !r.msg;}).length;
      var a=btn('Add '+ok+(ok===1?' document':' documents'),'btn-save',addAll);a.id='badd';a.disabled=!ok||busy;list.appendChild(a);
    }
    function addAll(){
      if(busy)return;busy=true;say('');var todo=rows.filter(function(r){return !r.msg;}),n=0,bad=0;
      function next(i){
        if(i>=todo.length){busy=false;res.textContent=n+' added'+(bad?', '+bad+' not added':'')+'.';drawList();
          if(imported.length)showApprove();reloadQuiet();return;}
        var r=todo[i];r.state='Adding…';drawList();
        if(r.earlier){
          L.addFile(r.earlier,r.file,r.year?String(r.year):'','Added with the first set-up','earlier').then(function(){n++;r.state='Added';next(i+1);},
            function(e){bad++;r.state='Not added: '+L.errText(e);next(i+1);});
          return;
        }
        Promise.resolve(sb.from('lib_documents').insert({category_id:+cs.value,type_id:+ty.value,title:r.title.trim()||r.file.name,audience:au.value,doc_year:r.year}).select('id')).then(function(d){
          if(d.error||!d.data||!d.data.length)throw d.error||new Error('That did not save.');
          var id=d.data[0].id;
          return L.addFile(id,r.file,'','',mode()).then(function(vid){return vid;},function(e){return Promise.resolve(sb.from('lib_documents').delete().eq('id',id)).then(function(){throw e;});});
        }).then(function(vid){n++;r.state='Added';if(needs(cs.value,ty.value)&&mode()==='draft')imported.push(vid);next(i+1);},
          function(e){bad++;r.state='Not added: '+L.errText(e);next(i+1);});
      }
      next(0);
    }
    function showApprove(){
      var a=btn('Approve all '+imported.length+' imported drafts','nbtn solid',function(){
        a.disabled=true;Promise.resolve(sb.rpc('lib_approve_drafts',{p_ids:imported})).then(function(r){
          if(r.error){say(L.errText(r.error),true);a.disabled=false;return;}
          say(r.data+' documents approved as “Approved before the library”.');imported=[];a.remove();reloadQuiet();});});
      a.id='bapprove';res.appendChild(document.createTextNode(' '));res.appendChild(a);
    }
    fi.onchange=function(){rows=[].slice.call(fi.files).map(function(file,i){var g=guess(file.name);return {i:i,file:file,title:g.title,year:g.year};});res.textContent='';drawList();};
    cs.addEventListener('change',drawList);
    box.appendChild(f);
  }
  function reloadQuiet(){return L.load(C).then(function(m){M=m;drawCats();drawStorage();});}

  // ---- categories and types ----
  function drawCats(){
    var box=$('cats');box.textContent='';
    M.cats.forEach(function(c){
      var sec=el('div','lcatrow'),n=M.docs.filter(function(d){return d.category_id===c.id;}).length;
      sec.appendChild(el('h3',null,c.name));
      sec.appendChild(el('p','sub',[c.keeps_versions?'Keeps versions':'One file per document',c.archive_only?'archive only':'',L.AUD[c.default_audience]+' by default',n+(n===1?' document':' documents')].filter(Boolean).join(' · ')));
      var ul=el('ul','glist');
      M.types.filter(function(t){return t.category_id===c.id;}).forEach(function(t){
        var li=el('li'),tn=M.docs.filter(function(d){return d.type_id===t.id;}).length;
        li.appendChild(el('span',null,t.name+(t.live_source?' (kept in another part of the site)':t.needs_approval?'':' (no approval needed)')));
        if(!t.live_source&&!tn)li.appendChild(btn('Remove','nbtn del',function(){Promise.resolve(sb.from('lib_types').delete().eq('id',t.id).select('id')).then(function(r){if(r.error){say('That type could not be removed.',true);return;}say('Type removed.');reloadQuiet();});}));
        ul.appendChild(li);
      });
      sec.appendChild(ul);
      var tf=el('form','saverow'),ti=el('input','field');ti.placeholder='New type, for example Newsletters';ti.setAttribute('aria-label','New type in '+c.name);ti.style.maxWidth='320px';ti.maxLength=80;
      var na=el('label','check'),ck=el('input');ck.type='checkbox';ck.checked=true;na.appendChild(ck);na.appendChild(document.createTextNode(' Needs approval'));
      tf.appendChild(ti);if(c.keeps_versions)tf.appendChild(na);
      tf.appendChild(btn('Add type','nbtn',function(){
        if(!ti.value.trim()){say('Type a name for the new type.',true);return;}
        Promise.resolve(sb.from('lib_types').insert({category_id:c.id,name:ti.value.trim(),needs_approval:c.keeps_versions?ck.checked:false,sort_order:200}).select('id')).then(function(r){
          if(r.error){say(/duplicate|unique/i.test(r.error.message)?'That type already exists in this category.':'That did not save.',true);return;}say('Type added.');reloadQuiet();});}));
      tf.onsubmit=function(e){e.preventDefault();};sec.appendChild(tf);
      if(!n&&!M.types.some(function(t){return t.category_id===c.id&&t.live_source;}))sec.appendChild(btn('Remove this empty category','nbtn del',function(){
        Promise.resolve(sb.from('lib_categories').delete().eq('id',c.id).select('id')).then(function(r){if(r.error){say('That category could not be removed.',true);return;}say('Category removed.');reloadQuiet();});}));
      box.appendChild(sec);
    });
    var f=el('form','bform');f.onsubmit=function(e){e.preventDefault();};f.appendChild(el('h2',null,'Add a category'));
    var nm=lab('Name',el('input','field'),f);nm.maxLength=80;var bl=lab('Short description',el('input','field'),f);bl.maxLength=300;
    var kv=el('label','check'),kc=el('input');kc.type='checkbox';kv.appendChild(kc);kv.appendChild(document.createTextNode(' Keep draft, approved and earlier versions'));f.appendChild(kv);
    var ar=el('label','check'),ac=el('input');ac.type='checkbox';ar.appendChild(ac);ar.appendChild(document.createTextNode(' Archive only (documents can never be deleted)'));f.appendChild(ar);
    var da=lab('Who can see its documents by default',el('select','field'),f);Object.keys(L.AUD).forEach(function(k){opt(da,k,L.AUD[k]);});da.value='members';
    f.appendChild(btn('Add category','btn-save',function(){
      if(!nm.value.trim()){say('Type a name for the category.',true);return;}
      Promise.resolve(sb.from('lib_categories').insert({name:nm.value.trim(),blurb:bl.value.trim(),keeps_versions:kc.checked,archive_only:ac.checked,default_audience:da.value,sort_order:100+M.cats.length}).select('id')).then(function(r){
        if(r.error){say(/duplicate|unique/i.test(r.error.message)?'That category already exists.':'That did not save.',true);return;}say('Category added.');reloadQuiet();});}));
    box.appendChild(f);
  }
  function drawStorage(){
    var box=$('storage');box.textContent='';
    Promise.resolve(sb.rpc('lib_storage_bytes')).then(function(r){
      var b=+r.data||0,cap=1073741824,pct=Math.min(100,Math.max(1,Math.round(b*100/cap)));
      box.appendChild(el('p',null,'The library holds '+L.mb(b)+' of files.'));
      var bar=el('div','lbar2'),i=el('i');i.style.width=pct+'%';bar.appendChild(i);box.appendChild(bar);
      box.appendChild(el('p','sub','The free Supabase plan gives 1 GB for all of the site’s files together (photos, newsletters, Board files and these). Each library file can be up to 25 MB.'));
    });
  }
  function draw(){
    $('loading').classList.add('hidden');
    var a=$('add1'),b=$('addn');a.textContent='';b.textContent='';addOne(a);addMany(b);drawCats();drawStorage();
    show();
  }
  // The page opens as a set of button cards; each card shows its own tool (#add, #many, #cats, #storage).
  function show(){
    var v=(location.hash||'').replace('#',''),ok=['add','many','cats','storage'].indexOf(v)>=0;
    function on(id,yes){$(id).classList.toggle('hidden',!yes);}
    $('hub').classList.toggle('hidden',ok);$('hub').style.display=ok?'none':'flex';on('view',ok);
    on('add1',v==='add');on('addn',v==='many');on('catsec',v==='cats');on('storsec',v==='storage');
    window.scrollTo(0,0);
  }
  window.addEventListener('hashchange',function(){say('');if(M)show();});
  $('out').addEventListener('click',function(){QGPC.signOut().then(function(){location.href='index.html';});});
  L.ctx().then(function(c){
    if(!c.staff){location.href=c.signedIn?'home.html':'library.html';return;}
    C=c;$('who-name').textContent=c.name;$('avatar').textContent=(c.member.first_name.charAt(0)+c.member.last_name.charAt(0)).toUpperCase();
    return L.load(c).then(function(m){M=m;draw();});
  }).catch(function(){$('loading').classList.add('hidden');say('This could not be loaded. Check the connection, then reload the page.',true);});
})();
