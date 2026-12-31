// library.html: home, category pages, search and the document page. Requires auth.js, board.js, library.js.
(function(){
  var L=QGPCLib,el=L.el,sb=QGPC.sb,$=function(i){return document.getElementById(i);};
  var C=null,M=null,busy=false,fview='cards',ftype=0,fyear='',ap=null,verForm=false,editing=false,conf=null;
  var TILES={'Guild Governance':'library-governance.svg','Operations':'library-operations.svg','Events':'library-events.svg','Reference':'library-reference.svg'};
  var STATUS={draft:['Draft','rust'],approved:['Approved','blue'],earlier:['Earlier version','gray']};

  function say(t,bad){var n=$('status');n.textContent=t||'';n.className='msg '+(bad?'err':'ok')+(t?'':' hidden');if(t&&bad)n.scrollIntoView({block:'nearest'});}
  function btn(text,cls,fn,label){var b=el('button',cls,text);b.type='button';if(label)b.setAttribute('aria-label',label);b.onclick=fn;return b;}
  function link(text,href,cls){var a=el('a',cls||'nbtn',text);a.href=href;return a;}
  function chip(t,cls){return el('span','chip '+(cls||'blue'),t);}
  function esc(t){return String(t==null?'':t);}

  // ---- what to show for a document ----
  function visibleDocs(){return M.all;}
  function liveHere(t){return M.all.some(function(d){return d.type_id===t.id;});}
  function catDocs(id){return visibleDocs().filter(function(d){return d.category_id===id;});}
  function bucketOf(d){return d.live==='newsletters'?L.NEWS_BUCKET:d.live?L.BOARD_BUCKET:L.BUCKET;}
  function fileBtns(d,v,solid){
    var s=el('span','acts');
    if(!v||!v.file_path)return s;
    var b=bucketOf(d),pic=/\.(pdf|png|jpe?g)$/i.test(v.file_name||'');
    function go(download){say('');L.fetchFile(b,v.file_path,v.file_name,download).catch(function(){say('Could not get that file. Please try again.',true);});}
    if(pic)s.appendChild(btn('Open','nbtn'+(solid?' solid':''),function(){go(false);},'Open '+d.title));
    s.appendChild(btn('Download','nbtn',function(){go(true);},'Download '+d.title));
    return s;
  }
  function docChips(d){
    var s=el('span','bchips'),t=L.type(M,d.type_id);
    if(t)s.appendChild(chip(t.name,'gray'));
    if(d.doc_year)s.appendChild(chip(String(d.doc_year),'gray'));
    if(d.live==='auction_notes')s.appendChild(chip(d.final?'Final':'Working notes',d.final?'blue':'rust'));
    else if(!L.current(d)&&L.drafts(d).length)s.appendChild(chip('Draft','rust'));
    else if(L.drafts(d).length&&(C.board||C.approver))s.appendChild(chip('New draft waiting','rust'));
    if(d.archived)s.appendChild(chip('Archived','gray'));
    if((C.staff&&!d.live)||d.audience==='committee')s.appendChild(chip(L.AUD[d.audience],d.audience==='committee'?'rust':'blue'));
    return s;
  }
  function docCard(d){
    var a=el('div','dcard'),cur=L.current(d)||L.drafts(d)[0];
    var t=el('a','dtitle',d.title);t.href='#doc/'+encodeURIComponent(d.id);a.appendChild(t);
    a.appendChild(docChips(d));
    if(d.description)a.appendChild(el('p','sub',d.description));
    else if(d.live)a.appendChild(el('p','sub',L.nice(d.date)));
    var f=el('div','acts');f.appendChild(link('Details','#doc/'+encodeURIComponent(d.id)));
    if(cur&&(L.current(d)))f.appendChild(fileBtns(d,cur,true));
    a.appendChild(f);return a;
  }

  // ---- home ----
  function home(){
    var box=$('content');box.textContent='';
    $('pg-title').textContent='Reference Library';
    if(C.staff){
      var tl=el('div','ptools');tl.style.marginBottom='16px';
      var a=el('a','acard');a.href='library-manage.html';var im=el('img');im.width=44;im.height=44;im.alt='';im.src='assets/tiles/library.svg';a.appendChild(im);
      var tx=el('span','tx');tx.appendChild(el('b',null,'Add or manage documents'));tx.appendChild(el('span',null,'Add documents, add many at once, add categories and types'));a.appendChild(tx);tl.appendChild(a);
      box.appendChild(tl);
    }
    if(C.board||C.approver){
      var dr=visibleDocs().filter(function(d){return L.drafts(d).length||(d.live&&d.versions[0]&&d.versions[0].status==='draft');});
      if(dr.length){var w=el('section','blue-note lnote');w.appendChild(el('h3',null,'Drafts to review'));
        var ul=el('ul');dr.slice(0,8).forEach(function(d){var li=el('li'),a=el('a',null,d.title);a.href='#doc/'+encodeURIComponent(d.id);li.appendChild(a);ul.appendChild(li);});
        w.appendChild(ul);box.appendChild(w);}
    }
    var g=el('div','ptools');
    M.cats.forEach(function(c){
      var docs=catDocs(c.id),a=el('a','acard');a.href='#cat/'+c.id;
      var im=el('img');im.width=44;im.height=44;im.alt='';im.src='assets/tiles/'+(TILES[c.name]||'library.svg');a.appendChild(im);
      var tx=el('span','tx'),b=el('b',null,c.name);b.appendChild(el('span','pl gray',docs.length+(docs.length===1?' document':' documents')));
      tx.appendChild(b);tx.appendChild(el('span',null,c.blurb));a.appendChild(tx);g.appendChild(a);
    });
    if(!M.cats.length)g.appendChild(el('p','muted','The library has no categories yet.'));
    box.appendChild(g);
    if(!C.signedIn)box.appendChild(el('p','muted lsignin','Members see more documents after signing in.'));
  }

  // ---- category ----
  function category(id){
    var c=L.cat(M,id),box=$('content');box.textContent='';
    if(!c){home();return;}
    $('pg-title').textContent=c.name;
    var back=link('Back to the library','#home','backlink');box.appendChild(back);
    box.appendChild(el('p','sub',c.blurb));
    var docs=catDocs(id),types=M.types.filter(function(t){return t.category_id===id&&(!t.live_source||liveHere(t));});
    var bar=el('div','lbar'),seg=el('div','seg');seg.setAttribute('role','group');seg.setAttribute('aria-label','Show as');
    [['cards','Cards'],['list','List of titles and dates']].forEach(function(x){var b=btn(x[1],'nbtn'+(fview===x[0]?' solid':''),function(){fview=x[0];category(id);});b.setAttribute('aria-pressed',fview===x[0]);seg.appendChild(b);});
    bar.appendChild(seg);
    var yrs=[];docs.forEach(function(d){if(d.doc_year&&yrs.indexOf(d.doc_year)<0)yrs.push(d.doc_year);});yrs.sort(function(a,b){return b-a;});
    if(yrs.length){var lb=el('label','ypick','Year '),sel=el('select','field');sel.style.margin='0';
      var o=el('option',null,'All years');o.value='';sel.appendChild(o);yrs.forEach(function(y){var p=el('option',null,String(y));p.value=y;sel.appendChild(p);});sel.value=fyear;
      sel.onchange=function(){fyear=sel.value;category(id);};lb.appendChild(sel);bar.appendChild(lb);}
    box.appendChild(bar);
    // past Beginner's Piecing classes, for members
    if(/^events$/i.test(c.name))QGPC.me().then(function(me){
      if(!me.member||!bar.parentNode)return;
      var a=link('','class-history.html','acard');a.id='past-classes';var im=el('img');im.src='assets/tiles/beginners-class.svg';im.alt='';im.width=44;im.height=44;a.appendChild(im);
      var tx=el('span','tx');tx.appendChild(el('b',null,'Beginner\u2019s Piecing Classes'));tx.appendChild(el('span',null,'Past classes: students, teachers, dates and materials'));a.appendChild(tx);
      if(!document.getElementById('past-classes'))box.insertBefore(a,bar);
    });
    var tb=el('div','seg');tb.setAttribute('role','group');tb.setAttribute('aria-label','Type');
    [{id:0,name:'All'}].concat(types).forEach(function(t){var b=btn(t.name,'nbtn'+(ftype===t.id?' solid':''),function(){ftype=t.id;category(id);});b.setAttribute('aria-pressed',ftype===t.id);tb.appendChild(b);});
    box.appendChild(tb);
    var pt=ftype&&L.type(M,ftype);
    if(pt&&pt.live_source==='programs'){bar.remove();box.appendChild(QGPCSpeakers.view());return;}
    var list=docs.filter(function(d){return (!ftype||d.type_id===ftype)&&(!fyear||String(d.doc_year)===String(fyear));});
    list.sort(function(a,b){return (L.updated(b)||'').localeCompare(L.updated(a)||'')||a.title.localeCompare(b.title);});
    draw(list,box,'Nothing here yet.');
  }
  function statusText(d){return d.archived?'Archived':d.live==='auction_notes'?(d.final?'Final':'Working'):(d.live==='role_history'||d.live==='assets'||d.live==='programs')?'Current':d.live==='newsletters'?'Published':L.current(d)?'Approved':'Draft';}
  function draw(list,box,none){
    if(!list.length){box.appendChild(el('p','empty',none));return;}
    if(fview==='cards'){var g=el('div','lgrid');list.forEach(function(d){g.appendChild(docCard(d));});box.appendChild(g);return;}
    var t=el('table','ltable'),h=el('tr');['Title','Type','Year','Updated','Status'].forEach(function(x){h.appendChild(el('th',null,x));});
    var th=el('thead');th.appendChild(h);t.appendChild(th);var tb=el('tbody');
    list.forEach(function(d){
      var r=el('tr'),td=el('td'),a=el('a',null,d.title);a.href='#doc/'+encodeURIComponent(d.id);td.appendChild(a);r.appendChild(td);
      var ty=L.type(M,d.type_id);r.appendChild(el('td',null,ty?ty.name:''));r.appendChild(el('td',null,d.doc_year?String(d.doc_year):''));
      r.appendChild(el('td',null,L.nice(L.updated(d))));
      r.appendChild(el('td',null,statusText(d)));tb.appendChild(r);
    });
    t.appendChild(tb);var w=el('div','twrap');w.appendChild(t);box.appendChild(w);
  }

  // ---- search ----
  function search(q){
    var box=$('content');box.textContent='';$('pg-title').textContent='Search results';
    box.appendChild(link('Back to the library','#home','backlink'));
    $('q').value=q;
    var list=visibleDocs().filter(function(d){return L.matches(M,d,q);});
    box.appendChild(el('p','sub',list.length+(list.length===1?' document':' documents')+' for “'+q+'”.'));
    draw(list,box,'No documents match. Try fewer words, or a topic such as “binding”.');
  }

  // ---- document ----
  function stat(v){var s=STATUS[v.status]||['',''];return chip(s[0],s[1]);}
  function approvalText(v){
    if(v.status==='draft')return 'Not approved yet';
    var t=[];if(v.approved_on)t.push(L.nice(v.approved_on));if(v.approved_how)t.push(v.approved_how);if(v.approved_by_name&&C.staff)t.push('recorded by '+v.approved_by_name);
    return t.join(' · ')||'Approved';
  }
  function act(q,done,after){
    if(busy)return;busy=true;say('');
    Promise.resolve(q).then(function(r){
      busy=false;
      if(r&&r.error){say(L.errText(r.error),true);return;}
      if(r&&Array.isArray(r.data)&&!r.data.length){say('That did not save. Please refresh the page and try again.',true);return;}
      ap=null;conf=null;verForm=false;editing=false;say(done);return reload().then(function(){if(after)after(r);});
    },function(e){busy=false;say(L.errText(e),true);});
  }
  function reload(){return L.load(C).then(function(m){M=m;route();});}

  function docPage(id){
    var d=L.doc(M,id),box=$('content');box.textContent='';
    if(!d){box.appendChild(el('p','empty','That document was not found, or you do not have access to it.'));box.appendChild(link('Back to the library','#home','backlink'));return;}
    var c=L.cat(M,d.category_id),t=L.type(M,d.type_id);
    $('pg-title').textContent=d.title;
    // opened from the Asset Manager page: go back there, not to Operations
    if(d.live==='assets'&&/[?&]back=asset-manager(&|$)/.test(location.search))box.appendChild(link('Back to Asset Manager','asset-manager.html','backlink'));
    else box.appendChild(link('Back to '+c.name,'#cat/'+c.id,'backlink'));
    var p=el('section','panel');p.appendChild(docChips(d));
    if(d.description)p.appendChild(el('p',null,d.description));
    if(d.topics&&d.topics.length){var tg=el('p','topics');d.topics.forEach(function(x){var a=el('a','chip blue',x);a.href='#q/'+encodeURIComponent(x);tg.appendChild(a);});p.appendChild(tg);}
    if(d.live==='board_minutes'||d.live==='board_reports'){
      var n=el('p','sub','Kept in the Board section ('+L.nice(d.date)+'). It is shown here as it is stored there, with no second copy.');p.appendChild(n);
      if(d.body&&!d.versions[0].file_path)p.appendChild(el('div','doctext',d.body));
    }
    if(d.live==='newsletters')p.appendChild(el('p','sub','Kept in the Newsletters area and added here when it is published. It is shown here as it is stored there, with no second copy.'));
    if(d.live==='role_history'){p.appendChild(el('p','sub','Kept with the Board roles on the site. It is shown here as it is stored there, with no second copy.'));p.appendChild(roleHistory());}
    if(d.live==='assets'){
      p.appendChild(el('p','sub','Kept on the Asset Manager page. It is shown here as it is stored there, with no second copy. Visible to Board members, the Asset Manager and Administrators.'));
      p.appendChild(QGPCAssets.list({rows:M.assetRows,tools:true,views:true,emptyText:'No assets have been entered yet.'}).node);
      if(C.isAdmin||C.has('asset_manager')){var am=el('p','sub'),aa=el('a',null,'Open the Asset Manager page');aa.href='asset-manager.html';am.appendChild(aa);p.appendChild(am);}
    }
    if(d.live==='programs'){
      p.appendChild(el('p','sub','Kept in Program Planning and on the Vice President\u2019s Page. It is shown here as it is stored there, read-only. Visible to the Program Chair, the Vice President and Administrators.'));
      p.appendChild(QGPCSpeakers.view());
    }
    if(d.live==='auction_notes'){p.appendChild(el('p','sub','Kept on the auction page. It is shown here as it is stored there, with no second copy.'));p.appendChild(auctionNotes(d));}
    var cur=L.current(d);
    if(cur){var cn=el('section','blue-note');cn.appendChild(el('h3',null,'Current version'+(cur.label?': '+cur.label:'')));
      cn.appendChild(el('p',null,approvalText(cur)));if(cur.note)cn.appendChild(el('p','sub',cur.note));cn.appendChild(fileBtns(d,cur,true));p.appendChild(cn);}
    else if(!L.drafts(d).length&&!d.live)p.appendChild(el('p','empty','No file has been added yet.'));
    box.appendChild(p);
    // versions
    if(d.versions.length>1||(d.versions.length&&!cur)){
      var vs=el('section','panel');vs.appendChild(el('h2',null,c.keeps_versions?'Versions':'File'));
      var ul=el('ul','docs');
      d.versions.slice().sort(function(a,b){return String(b.created_at).localeCompare(String(a.created_at));}).forEach(function(v){
        var li=el('li'),dt=el('div','dt');dt.appendChild(el('b',null,v.label||v.file_name));
        var ch=el('span','bchips');ch.appendChild(stat(v));dt.appendChild(ch);
        dt.appendChild(el('span','sub',approvalText(v)+(v.file_name?' · '+v.file_name:'')+(v.size_bytes?' · '+L.mb(v.size_bytes):'')));
        li.appendChild(dt);
        var ac=el('div','acts');ac.appendChild(fileBtns(d,v,false));
        if(!d.live&&C.approver){
          if(v.status==='draft')ac.appendChild(btn('Approve','nbtn solid',function(){ap=v.id;conf=null;docPage(id);var e=$('apdate');if(e)e.focus();},'Approve '+(v.label||v.file_name)));
          if(v.status==='approved'&&c.keeps_versions&&t&&t.needs_approval)ac.appendChild(btn('Return to draft','nbtn',function(){act(sb.rpc('lib_return_to_draft',{p_id:v.id}),'Returned to draft.');}));
        }
        if(!d.live&&C.staff&&v.status==='draft')ac.appendChild(btn('Delete draft','nbtn del',function(){conf='v:'+v.id;docPage(id);}));
        li.appendChild(ac);
        if(ap===v.id)li.appendChild(approveForm(v));
        if(conf==='v:'+v.id)li.appendChild(confirm('Delete this draft? This cannot be undone.','Yes, delete it',function(){
          act(sb.rpc('lib_delete_draft',{p_id:v.id}).then(function(r){if(!r.error&&r.data)sb.storage.from(L.BUCKET).remove([r.data]);return r;}),'Draft deleted.');}));
        ul.appendChild(li);
      });
      vs.appendChild(ul);box.appendChild(vs);
    }
    if((d.live==='board_minutes'||d.live==='board_reports')&&C.board){var bl=el('p','sub');var a=el('a',null,'Open the Board section');a.href=d.live==='board_minutes'?'board-minutes.html':'board-reports.html';bl.appendChild(a);box.appendChild(bl);}
    if(C.staff&&!d.live)box.appendChild(staffTools(d,c,t));
  }
  function roleHistory(){
    var wrap=el('div','rhist'),byYear={},yrs=[];
    M.roleRows.forEach(function(r){if(!byYear[r.year]){byYear[r.year]=[];yrs.push(r.year);}byYear[r.year].push(r);});
    yrs.sort(function(a,b){return b-a;});
    var bar=el('label','ypick','Year '),sel=el('select','field');sel.style.margin='0';sel.id='rhyear';
    yrs.forEach(function(y){var o=el('option',null,String(y));o.value=y;sel.appendChild(o);});bar.appendChild(sel);wrap.appendChild(bar);
    var out=el('div');wrap.appendChild(out);
    function show(){out.textContent='';var ul=el('ul','docs');byYear[sel.value].slice().sort(function(a,b){return a.role_label.localeCompare(b.role_label);}).forEach(function(r){
      var li=el('li'),dt=el('div','dt');dt.appendChild(el('b',null,r.role_label));dt.appendChild(el('span','sub',r.first_name+' '+r.last_name+(r.note?' · '+r.note:'')));li.appendChild(dt);ul.appendChild(li);});out.appendChild(ul);}
    sel.onchange=show;show();return wrap;
  }
  function auctionNotes(d){
    var wrap=el('div','anotes'),ns=M.notes.filter(function(n){return n.year===d.year;});
    var acts=el('div','acts');
    acts.appendChild(link('Open the notes on the auction page','auction-notes.html?year='+d.year));
    acts.appendChild(btn('Print or save as PDF','nbtn',function(){window.print();}));wrap.appendChild(acts);
    if(!ns.length)wrap.appendChild(el('p','empty','No entries yet.'));
    ns.forEach(function(n){
      var e=el('article','anote');e.appendChild(el('h3',null,n.title));e.appendChild(el('p','sub',L.nice(n.entry_date)+(n.author_name?' · '+n.author_name:'')));
      if(n.body)e.appendChild(el('div','doctext',n.body));
      M.noteFiles.filter(function(f){return f.note_id===n.id;}).forEach(function(f){
        var row=el('div','acts');row.appendChild(el('span','sub',f.file_name+' · '+L.mb(f.size_bytes||0)));
        var pic=/\.(pdf|png|jpe?g)$/i.test(f.file_name);
        function go(dl){L.fetchFile('auction-notes',f.file_path,f.file_name,dl).catch(function(){say('Could not get that file. Please try again.',true);});}
        if(pic)row.appendChild(btn('Open','nbtn',function(){go(false);},'Open '+f.file_name));
        row.appendChild(btn('Download','nbtn',function(){go(true);},'Download '+f.file_name));e.appendChild(row);});
      wrap.appendChild(e);
    });
    return wrap;
  }
  function confirm(text,yes,fn){
    var cf=el('div','confirm bwide');cf.setAttribute('role','alert');cf.appendChild(el('p',null,text));
    var r=el('div','saverow');r.appendChild(btn(yes,'btn-del solid',fn));r.appendChild(btn('Keep it','btn-cancel',function(){conf=null;route();}));cf.appendChild(r);return cf;
  }
  function approveForm(v){
    var f=el('form','bform small');f.onsubmit=function(e){e.preventDefault();};
    var l1=el('label',null,'Date approved'),dt=el('input','field');dt.type='date';dt.id='apdate';dt.value=L.today();dt.max=L.today();l1.appendChild(dt);f.appendChild(l1);
    var l2=el('label',null,'How it was approved'),sel=el('select','field');L.HOW.concat(['Approved before the library']).forEach(function(h){var o=el('option',null,h);o.value=h;sel.appendChild(o);});l2.appendChild(sel);f.appendChild(l2);
    var r=el('div','saverow');
    r.appendChild(btn('Mark approved','btn-save',function(){
      var how=sel.value;if(how!=='Approved before the library'&&!dt.value){say('Enter the date it was approved.',true);return;}
      act(sb.rpc('lib_approve_version',{p_id:v.id,p_date:how==='Approved before the library'?null:dt.value,p_how:how}),'Approved.');}));
    r.appendChild(btn('Cancel','btn-cancel',function(){ap=null;route();}));f.appendChild(r);return f;
  }
  function staffTools(d,c,t){
    var s=el('section','panel'),a=el('div','acts');s.appendChild(el('h2',null,'Librarian tools'));
    a.appendChild(btn('Add a new '+(c.keeps_versions?'version':'file'),'nbtn solid',function(){verForm=!verForm;editing=false;docPage(d.id);}));
    a.appendChild(btn('Edit details','nbtn',function(){editing=!editing;verForm=false;docPage(d.id);}));
    a.appendChild(btn(d.archived?'Bring back from archive':'Archive','nbtn',function(){act(sb.from('lib_documents').update({archived:!d.archived}).eq('id',d.id).select('id'),d.archived?'It is back in the library.':'Archived. It is kept, marked Archived.');}));
    if(c.archive_only)a.appendChild(el('span','sub','Governance documents are archived, never deleted.'));
    else a.appendChild(btn('Delete','nbtn del',function(){conf='d';docPage(d.id);}));
    s.appendChild(a);
    if(conf==='d')s.appendChild(confirm('Delete “'+d.title+'” and all its versions? This cannot be undone.','Yes, delete it',function(){
      var paths=d.versions.map(function(v){return v.file_path;});
      act(sb.from('lib_documents').delete().eq('id',d.id).select('id').then(function(r){if(!r.error&&r.data&&r.data.length)sb.storage.from(L.BUCKET).remove(paths);return r;}),'Deleted.',function(){location.hash='#cat/'+c.id;});}));
    if(verForm)s.appendChild(versionForm(d,c,t));
    if(editing)s.appendChild(editForm(d));
    return s;
  }
  function versionForm(d,c,t){
    var f=el('form','bform small');f.onsubmit=function(e){e.preventDefault();};
    var l=el('label',null,'File (PDF or picture)'),fi=el('input','field');fi.type='file';fi.accept='.pdf,.jpg,.jpeg,.png';l.appendChild(fi);f.appendChild(l);
    f.appendChild(el('p','sub','PDF, JPG or PNG only, up to 25 MB. In Word, Excel or PowerPoint use Save As and choose PDF. For a slide show choose “Minimum size (publishing online)”.'));
    var l2=el('label',null,'Version name (for example “2027 update”)'),nm=el('input','field');nm.maxLength=60;l2.appendChild(nm);f.appendChild(l2);
    var l3=el('label',null,'What changed (optional)'),nt=el('input','field');nt.maxLength=500;l3.appendChild(nt);f.appendChild(l3);
    var needs=c.keeps_versions&&t&&t.needs_approval,mode='draft';
    if(needs){var fs=el('fieldset','bchoice');fs.appendChild(el('legend',null,'Add it as'));
      [['draft','A draft for review'],['approved_before','Already approved (before the library)']].forEach(function(x,i){var lb=el('label','check'),r=el('input');r.type='radio';r.name='mode';r.value=x[0];if(!i)r.checked=true;r.onchange=function(){mode=x[0];};lb.appendChild(r);lb.appendChild(document.createTextNode(' '+x[1]));fs.appendChild(lb);});f.appendChild(fs);}
    var r=el('div','saverow'),go=btn('Add it','btn-save',function(){
      var file=fi.files&&fi.files[0];if(!file){say('Choose a file first.',true);return;}
      if(!L.okFile(file.name)){say('Only PDF and picture (JPG, PNG) files can be added. Save it as a PDF first.',true);return;}
      if(file.size>L.MAX){say('That file is over 25 MB. Please make it smaller.',true);return;}
      go.disabled=true;act(L.addFile(d.id,file,nm.value,nt.value,mode).then(function(){return {};}).catch(function(e){return {error:e};}),needs&&mode==='draft'?'Added as a draft.':'Added.');
    });
    r.appendChild(go);r.appendChild(btn('Cancel','btn-cancel',function(){verForm=false;route();}));f.appendChild(r);return f;
  }
  function editForm(d){
    var f=el('form','bform small');f.onsubmit=function(e){e.preventDefault();};
    function fld(label,node){var l=el('label',null,label);l.appendChild(node);f.appendChild(l);return node;}
    var ti=el('input','field');ti.value=d.title;ti.maxLength=150;fld('Title',ti);
    var de=el('textarea','field');de.value=d.description||'';de.maxLength=1000;de.style.minHeight='80px';fld('Description',de);
    var tp=el('input','field');tp.value=(d.topics||[]).join(', ');fld('Topics, separated by commas',tp);
    var au=el('select','field');Object.keys(L.AUD).forEach(function(k){var o=el('option',null,L.AUD[k]);o.value=k;au.appendChild(o);});au.value=d.audience;fld('Who can see it',au);
    var yr=el('input','field');yr.type='number';yr.min=1900;yr.max=2200;yr.value=d.doc_year||'';fld('Year (optional)',yr);
    var r=el('div','saverow');
    r.appendChild(btn('Save','btn-save',function(){
      if(!ti.value.trim()){say('A title is needed.',true);return;}
      var topics=tp.value.split(',').map(function(x){return x.trim();}).filter(Boolean).slice(0,12);
      act(sb.from('lib_documents').update({title:ti.value.trim(),description:de.value.trim(),topics:topics,audience:au.value,doc_year:yr.value?+yr.value:null}).eq('id',d.id).select('id'),'Saved.');}));
    r.appendChild(btn('Cancel','btn-cancel',function(){editing=false;route();}));f.appendChild(r);return f;
  }

  // ---- routing ----
  function route(){
    var h=location.hash.replace(/^#/,''),p=h.split('/'),rest=decodeURIComponent(p.slice(1).join('/'));
    if(!M)return;
    $('loading')&&$('loading').remove();
    if(p[0]==='cat')category(+p[1]);
    else if(p[0]==='doc')docPage(rest);
    else if(p[0]==='q')search(rest);
    else home();
  }
  window.addEventListener('hashchange',function(){say('');ap=null;conf=null;verForm=false;editing=false;route();window.scrollTo(0,0);});
  $('sform').onsubmit=function(e){e.preventDefault();var v=$('q').value.trim();if(v)location.hash='#q/'+encodeURIComponent(v);else location.hash='#home';};
  $('out').addEventListener('click',function(){QGPC.signOut().then(function(){location.href='index.html';});});

  L.ctx().then(function(c){
    C=c;
    if(c.signedIn){$('homelink').href='home.html';$('brand').href='home.html';$('whoami').classList.remove('hidden');$('out').classList.remove('hidden');
      $('who-name').textContent=c.name||'';$('avatar').textContent=c.member?((c.member.first_name||'?').charAt(0)+(c.member.last_name||'').charAt(0)).toUpperCase():'';}
    return L.load(c).then(function(m){M=m;route();});
  }).catch(function(){$('content').textContent='';say('The library could not be loaded. Check the connection, then reload the page.',true);});
})();
