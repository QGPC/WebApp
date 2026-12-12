// auction-notes.html: Auction Committee Notes. The rules that count are in the database (supabase/108-library-completions.sql).
// Requires auth.js, shell.js, library.js.
window.QGPCAuctionNotes=function(ctx){
  var L=QGPCLib,el=L.el,sb=QGPC.sb,$=function(i){return document.getElementById(i);};
  var me=ctx.member.id,manager=ctx.isAdmin||ctx.has('auction_chair'),onCommittee=manager,years=[],year=null,notes=[],files=[],final=null,
      open=null,editId=null,confId=null,confFinal=null,busy=false;
  function say(t,bad){var n=$('status');n.textContent=t||'';n.className='msg '+(bad?'err':'ok')+(t?'':' hidden');if(t&&bad)n.scrollIntoView({block:'nearest'});}
  function btn(text,cls,fn,label){var b=el('button',cls,text);b.type='button';if(label)b.setAttribute('aria-label',label);b.onclick=fn;return b;}
  function canWrite(){return onCommittee&&!final;}
  function canEdit(n){return canWrite()&&(manager||n.created_by===me);}
  function fail(e){busy=false;say((e&&e.code==='P0001'&&e.message)||'That did not save. Please check the connection and try again.',true);}

  function load(){
    return Promise.all([
      sb.from('auction_notes').select('id,year,entry_date,title,body,author_name,created_by').eq('year',year).order('entry_date',{ascending:false}).order('created_at',{ascending:false}),
      sb.from('auction_note_files').select('id,note_id,file_path,file_name,size_bytes').eq('year',year),
      sb.from('auction_note_status').select('year,final_at,final_name').eq('year',year)
    ]).then(function(r){
      if(r[0].error||r[1].error||r[2].error)throw (r[0].error||r[1].error||r[2].error);
      notes=r[0].data||[];files=r[1].data||[];final=(r[2].data&&r[2].data[0])||null;
      $('loading').classList.add('hidden');draw();
    }).catch(function(){$('loading').classList.add('hidden');say('The notes could not be loaded. Check the connection, then reload the page.',true);});
  }
  function reload(msg){busy=false;open=editId=confId=confFinal=null;say(msg||'');return load();}

  function statusPanel(){
    var p=el('section','panel');
    if(final){
      p.appendChild(el('h2',null,'Final notes'));
      p.appendChild(el('p',null,'The committee finalized these notes'+(final.final_name?' ('+final.final_name+')':'')+' on '+L.nice(final.final_at)+'. Every signed-in member can read them in the Reference Library.'));
    }else{
      p.appendChild(el('h2',null,'Working notes'));
      p.appendChild(el('p',null,'Only the auction committee can see these. When the Auction Chair finalizes them, every signed-in member can read them in the Reference Library.'));
    }
    var a=el('div','acts');
    a.appendChild(btn('Print or save as PDF','nbtn',function(){window.print();}));
    var lib=el('a','nbtn','See it in the Reference Library');lib.href='library.html#doc/'+encodeURIComponent('an:'+year);a.appendChild(lib);
    if(manager&&notes.length&&!final)a.appendChild(btn('Finalize the notes','nbtn solid',function(){confFinal='f';draw();}));
    if(manager&&final)a.appendChild(btn('Reopen the notes','nbtn',function(){confFinal='r';draw();}));
    p.appendChild(a);
    if(confFinal){
      var cf=el('div','confirm bwide');cf.setAttribute('role','alert');
      cf.appendChild(el('p',null,confFinal==='f'?'Finalize the '+year+' notes? Nobody can add, change or delete entries until you reopen them, and every signed-in member can then read them.':'Reopen the '+year+' notes? They go back to being working notes that only the committee can see.'));
      var r=el('div','saverow');
      r.appendChild(btn(confFinal==='f'?'Yes, finalize':'Yes, reopen','btn-save',function(){
        if(busy)return;busy=true;
        Promise.resolve(sb.rpc(confFinal==='f'?'auction_notes_finalize':'auction_notes_reopen',{p_year:year})).then(function(x){
          if(x.error){fail(x.error);return;}reload(confFinal==='f'?'The notes are final.':'The notes are open again.');},function(e){fail(e);});}));
      r.appendChild(btn('Cancel','btn-cancel',function(){confFinal=null;draw();}));cf.appendChild(r);p.appendChild(cf);
    }
    return p;
  }
  function fileRow(f,n){
    var row=el('div','acts');row.appendChild(el('span','sub',f.file_name+' · '+L.mb(f.size_bytes||0)));
    function go(dl){say('');L.fetchFile('auction-notes',f.file_path,f.file_name,dl).catch(function(){say('Could not get that file. Please try again.',true);});}
    row.appendChild(btn('Open','nbtn',function(){go(false);},'Open '+f.file_name));
    row.appendChild(btn('Download','nbtn',function(){go(true);},'Download '+f.file_name));
    if(editId===n.id&&canEdit(n))row.appendChild(btn('Remove file','nbtn del',function(){
      if(busy)return;busy=true;
      Promise.resolve(sb.from('auction_note_files').delete().eq('id',f.id).select('id')).then(function(r){
        if(r.error||!r.data||!r.data.length){fail(r.error);return;}sb.storage.from('auction-notes').remove([f.file_path]);var keep=editId;reload('File removed.').then(function(){editId=keep;draw();});},function(e){fail(e);});},'Remove '+f.file_name));
    return row;
  }
  // Upload chosen files for a note, one by one; resolves to the number that failed.
  function attach(noteId,list){
    var bad=0;
    return list.reduce(function(p,file){return p.then(function(){
      if(!L.okFile(file.name)||file.size>L.MAX){bad++;return;}
      var path=L.path(file).replace(/^docs\//,'notes/'+year+'/');
      return sb.storage.from('auction-notes').upload(path,file,{contentType:L.mime(file.name)}).then(function(u){
        if(u.error){bad++;return;}
        return Promise.resolve(sb.from('auction_note_files').insert({note_id:noteId,year:year,file_path:path,file_name:file.name,size_bytes:file.size})).then(function(r){
          if(r.error){bad++;sb.storage.from('auction-notes').remove([path]);}});
      });});},Promise.resolve()).then(function(){return bad;});
  }
  function form(n){
    var f=el('form','bform');f.onsubmit=function(e){e.preventDefault();};f.appendChild(el('h2',null,n?'Change this entry':'Add an entry'));
    function lab(t,node){var l=el('label',null,t);l.appendChild(node);f.appendChild(l);return node;}
    var dt=lab('Date',el('input','field'));dt.type='date';dt.value=n?n.entry_date:L.today();
    var ti=lab('Title',el('input','field'));ti.maxLength=150;ti.value=n?n.title:'';
    var bd=lab('Notes',el('textarea','field'));bd.maxLength=20000;bd.value=n?n.body:'';bd.style.minHeight='160px';
    var fi=lab('Attach files (optional)',el('input','field'));fi.type='file';fi.multiple=true;fi.accept='.pdf,.jpg,.jpeg,.png';
    f.appendChild(el('p','sub','PDF, JPG or PNG only, up to 25 MB each. In Word, Excel or PowerPoint use Save As and choose PDF.'));
    var r=el('div','saverow'),go=btn(n?'Save':'Add the entry','btn-save',function(){
      if(busy)return;
      if(!ti.value.trim()){say('A title is needed.',true);return;}
      if(!dt.value){say('Choose the date.',true);return;}
      var chosen=[].slice.call(fi.files||[]),bad=chosen.filter(function(x){return !L.okFile(x.name)||x.size>L.MAX;});
      if(bad.length){say('“'+bad[0].name+'” cannot be added. Only PDF and picture files up to 25 MB are accepted. Save it as a PDF first.',true);return;}
      busy=true;go.disabled=true;say('');
      var q=n?sb.from('auction_notes').update({entry_date:dt.value,title:ti.value.trim(),body:bd.value.trim()}).eq('id',n.id).select('id')
              :sb.from('auction_notes').insert({year:year,entry_date:dt.value,title:ti.value.trim(),body:bd.value.trim()}).select('id');
      Promise.resolve(q).then(function(x){
        if(x.error||!x.data||!x.data.length){go.disabled=false;fail(x.error);return;}
        return attach(x.data[0].id,chosen).then(function(badN){reload(badN?'Saved, but '+badN+(badN===1?' file':' files')+' could not be attached.':(n?'Saved.':'Entry added.'));});
      },function(e){go.disabled=false;fail(e);});
    });
    r.appendChild(go);r.appendChild(btn('Cancel','btn-cancel',function(){open=editId=null;draw();}));f.appendChild(r);return f;
  }
  function entry(n){
    var a=el('article','anote panel');a.appendChild(el('h3',null,n.title));
    a.appendChild(el('p','sub',L.nice(n.entry_date)+(n.author_name?' · '+n.author_name:'')));
    if(n.body)a.appendChild(el('div','doctext',n.body));
    files.filter(function(f){return f.note_id===n.id;}).forEach(function(f){a.appendChild(fileRow(f,n));});
    if(canEdit(n)){
      var ac=el('div','acts noprint');
      ac.appendChild(btn('Change','nbtn',function(){editId=n.id;confId=null;draw();},'Change '+n.title));
      ac.appendChild(btn('Delete','nbtn del',function(){confId=n.id;editId=null;draw();},'Delete '+n.title));a.appendChild(ac);
    }
    if(editId===n.id)a.appendChild(form(n));
    if(confId===n.id){
      var cf=el('div','confirm bwide');cf.setAttribute('role','alert');cf.appendChild(el('p',null,'Delete “'+n.title+'” and its files? This cannot be undone.'));
      var r=el('div','saverow');
      r.appendChild(btn('Yes, delete it','btn-del solid',function(){
        if(busy)return;busy=true;var paths=files.filter(function(f){return f.note_id===n.id;}).map(function(f){return f.file_path;});
        Promise.resolve(sb.from('auction_notes').delete().eq('id',n.id).select('id')).then(function(x){
          if(x.error||!x.data||!x.data.length){fail(x.error);return;}if(paths.length)sb.storage.from('auction-notes').remove(paths);reload('Deleted.');},function(e){fail(e);});}));
      r.appendChild(btn('Keep it','btn-cancel',function(){confId=null;draw();}));cf.appendChild(r);a.appendChild(cf);
    }
    return a;
  }
  function draw(){
    var box=$('body');box.textContent='';
    $('pg-title').textContent=year+' Auction: Committee Notes';
    box.appendChild(statusPanel());
    if(canWrite()){
      var add=el('div','acts noprint');
      if(open==='new')box.appendChild(form(null));
      else add.appendChild(btn('+ Add an entry','nbtn solid',function(){open='new';editId=null;draw();}));
      if(add.firstChild)box.appendChild(add);
    }
    if(!notes.length){
      box.appendChild(el('p','empty',onCommittee||final?'No entries yet.':'The notes are for the auction committee until they are final.'));
      return;
    }
    notes.forEach(function(n){box.appendChild(entry(n));});
  }
  Promise.all([sb.from('auction_events').select('year').order('year',{ascending:false}),Promise.resolve(sb.rpc('auction_on_committee')).catch(function(){return {};})]).then(function(r){
    if(r[0].error||!r[0].data||!r[0].data.length){$('loading').classList.add('hidden');say('This page could not be loaded. Please refresh.',true);return;}
    years=r[0].data.map(function(x){return x.year;});onCommittee=manager||(r[1]&&r[1].data===true);
    var asked=+(location.search.match(/[?&]year=(\d{4})/)||[])[1];year=years.indexOf(asked)>=0?asked:years[0];
    var ys=$('year');years.forEach(function(y){var o=el('option',null,String(y));o.value=y;ys.appendChild(o);});ys.value=year;
    ys.onchange=function(){year=+ys.value;open=editId=confId=confFinal=null;say('');$('loading').classList.remove('hidden');load();};
    return load();
  }).catch(function(){$('loading').classList.add('hidden');say('This page could not be loaded. Please refresh.',true);});
};
