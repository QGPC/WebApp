// Agendas, minutes and financial reports: one script for the three pages.
// QGPCBoardDocs('agenda' | 'minutes' | 'reports', ctx). Requires auth.js and board.js.
window.QGPCBoardDocs=function(kind,ctx){
  var B=QGPCBoard,el=B.el,sb=QGPC.sb,can=B.can(ctx);
  var $=function(i){return document.getElementById(i)};
  var K={
    agenda:{table:'board_agendas',folder:'agendas',date:'meeting_date',edit:can.agenda,approve:false,one:'agenda',add:'+ Add agenda',who:'The President'},
    minutes:{table:'board_minutes',folder:'minutes',date:'meeting_date',edit:can.secretary,approve:true,one:'minutes',add:'+ Add minutes',who:'The Secretary'},
    reports:{table:'board_reports',folder:'reports',date:'report_date',edit:can.reports,approve:true,one:'financial report',add:'+ Add a report',who:'The Treasurer'}
  }[kind];
  var approver=K.approve&&can.secretary;
  var rows=[],meetings=[],year=null,pick=null,openId=null,confirmId=null,approveId=null,editing=null,busy=false;

  $('lead').textContent=K.edit?'Add, change and delete. New ones stay drafts until you publish them.'
    :approver?'Read what is published and mark it approved.':'Read only. '+K.who+' keeps these.';

  function say(t,bad){var n=$('status');n.textContent=t||'';n.className='msg '+(bad?'err':'ok')+(t?'':' hidden');if(t&&bad)n.scrollIntoView({block:'nearest'});}
  function btn(text,cls,fn,label){var b=el('button',cls,text);b.type='button';if(label)b.setAttribute('aria-label',label);b.onclick=fn;return b;}
  function name(d){return kind==='agenda'?'the '+B.nice(d.meeting_date)+' agenda':'“'+d.title+'”';}
  function meeting(date){return meetings.filter(function(m){return m.date===date;})[0];}
  // Drafts are only shown to the people who can change them.
  function visible(){return rows.filter(function(d){return d.status==='published'||K.edit;});}

  function load(){
    return Promise.all([sb.from(K.table).select('*').order(K.date,{ascending:false}).order('created_at',{ascending:false}),B.meetings()]).then(function(r){
      if(r[0].error)throw r[0].error;
      rows=r[0].data||[];meetings=r[1];$('loading').classList.add('hidden');draw();
    }).catch(function(){$('loading').classList.add('hidden');say('This could not be loaded. Check the connection, then reload the page.',true);});
  }
  function changed(text){say(text);return load();}
  function act(q,done){
    if(busy)return;busy=true;say('');
    Promise.resolve(q).then(function(r){
      busy=false;
      if(r.error){say((r.error.code==='P0001'&&r.error.message)||'That did not save. Please refresh the page and try again.',true);return;}
      if(r.data&&Array.isArray(r.data)&&!r.data.length){say('That did not save. Please refresh the page and try again.',true);return;}
      confirmId=approveId=null;changed(done);
    },function(){busy=false;say('That did not save. Check the connection and try again.',true);});
  }

  function chips(d){
    var s=el('span','bchips');
    if(K.edit||approver)s.appendChild(el('span','chip '+(d.status==='published'?'blue':'rust'),d.status==='published'?'Published':'Draft'));
    if(d.approved_on){var a=el('span','chip blue','✓ Approved '+B.nice(d.approved_on));if(d.approved_by_name)a.title='Marked by '+d.approved_by_name;s.appendChild(a);}
    return s;
  }
  function actions(d){
    var a=el('div','acts'),pub=d.status==='published';
    if(kind!=='agenda'&&d.body)a.appendChild(btn(openId===d.id?'Close':'Read','nbtn',function(){openId=openId===d.id?null:d.id;draw();},(openId===d.id?'Close ':'Read ')+name(d)));
    if(d.file_path)a.appendChild(btn('Download','nbtn',function(){say('');B.download(d.file_path,d.file_name).catch(function(){say('Could not get that file. Please try again.',true);});},'Download '+d.file_name));
    if(approver&&pub){
      if(d.approved_on)a.appendChild(btn('Remove approval','nbtn',function(){act(sb.rpc('board_set_approval',{p_kind:kind,p_id:d.id,p_date:null}),'Approval removed.');}));
      else a.appendChild(btn('Mark approved','nbtn solid',function(){approveId=d.id;confirmId=null;draw();$('apdate').focus();}));
    }
    if(K.edit){
      a.appendChild(pub
        ?btn('Return to draft','nbtn',function(){act(sb.from(K.table).update({status:'draft'}).eq('id',d.id).select('id'),'Returned to draft. Only those who can change it see it now.'+(d.approved_on?' The approval was removed.':''));})
        :btn('Publish','nbtn solid',function(){act(sb.from(K.table).update({status:'published'}).eq('id',d.id).select('id'),'Published. The Board can now see it.');}));
      a.appendChild(btn('Edit','nbtn',function(){openForm(d);},'Edit '+name(d)));
      a.appendChild(btn('Delete','nbtn del',function(){confirmId=d.id;approveId=null;draw();},'Delete '+name(d)));
    }
    return a;
  }
  function extras(d,li){
    if(approveId===d.id){
      var box=el('div','bform small'),lab=el('label',null,'Date approved'),inp=el('input','field');
      inp.type='date';inp.id='apdate';inp.value=B.today();inp.max=B.today();lab.appendChild(inp);box.appendChild(lab);
      var row=el('div','saverow');
      row.appendChild(btn('Mark approved','btn-save',function(){
        if(!inp.value){say('Choose the date it was approved.',true);return;}
        act(sb.rpc('board_set_approval',{p_kind:kind,p_id:d.id,p_date:inp.value}),'Marked approved.');
      }));
      row.appendChild(btn('Cancel','btn-cancel',function(){approveId=null;draw();}));
      box.appendChild(row);li.appendChild(box);
    }
    if(confirmId===d.id){
      var cf=el('div','confirm bwide');cf.setAttribute('role','alert');
      cf.appendChild(el('p',null,'Delete '+name(d)+'? This cannot be undone.'));
      var rw=el('div','saverow');
      var yes=btn('Yes, delete it','btn-del solid',function(){
        if(busy)return;busy=true;yes.disabled=true;
        sb.from(K.table).delete().eq('id',d.id).select('id').then(function(r){
          busy=false;
          if(r.error||!r.data||!r.data.length){yes.disabled=false;say('That was not deleted. Please refresh the page and try again.',true);return;}
          if(d.file_path)sb.storage.from(B.BUCKET).remove([d.file_path]);
          confirmId=null;if(editing&&editing.id===d.id)closeForm();changed('Deleted.');
        });
      });
      rw.appendChild(yes);rw.appendChild(btn('Keep it','btn-cancel',function(){confirmId=null;draw();}));
      cf.appendChild(rw);li.appendChild(cf);
    }
  }

  function draw(){
    var list=visible(),body=$('body');body.textContent='';
    $('add').classList.toggle('hidden',!K.edit);
    if(kind==='agenda')drawAgenda(list,body);else drawList(list,body);
  }
  function drawAgenda(list,body){
    var sel=$('pick'),today=B.today();
    $('pickwrap').classList.toggle('hidden',!list.length);
    if(!list.length){$('title').textContent='No agenda yet';body.appendChild(el('p','muted',K.edit?'Press “+ Add agenda” to start one.':'No agenda has been published yet.'));return;}
    var cur=list.filter(function(d){return d.id===pick;})[0];
    if(!cur){
      var next=list.filter(function(d){return d.meeting_date>=today;});
      cur=next.length?next[next.length-1]:list[0];pick=cur.id;
    }
    sel.textContent='';
    list.forEach(function(d){var o=el('option',null,B.nice(d.meeting_date)+(d.status==='draft'?' (draft)':''));o.value=d.id;sel.appendChild(o);});
    sel.value=cur.id;
    $('title').textContent=B.nice(cur.meeting_date);
    if(K.edit)body.appendChild(chips(cur));
    var m=meeting(cur.meeting_date);
    body.appendChild(el('p','muted',m?([m.time,m.place].filter(Boolean).join(' · ')||'No time or place on the calendar yet.'):'This date is no longer on the President’s Calendar.'));
    var lines=cur.body.split('\n').map(function(s){return s.trim();}).filter(Boolean);
    if(lines.length){var ol=el('ol','agl');lines.forEach(function(t){ol.appendChild(el('li',null,t));});body.appendChild(ol);}
    if(cur.file_name)body.appendChild(el('p','muted','Attached file: '+cur.file_name));
    body.appendChild(actions(cur));
    extras(cur,body);
  }
  function drawList(list,body){
    var years=[+B.today().slice(0,4)];
    list.forEach(function(d){var y=+d[K.date].slice(0,4);if(years.indexOf(y)<0)years.push(y);});
    years.sort(function(a,b){return b-a;});
    if(year===null)year=list.length?+list[0][K.date].slice(0,4):years[0];
    if(years.indexOf(year)<0)year=years[0];
    var sel=$('year');sel.textContent='';
    years.forEach(function(y){var o=el('option',null,String(y));o.value=y;sel.appendChild(o);});
    sel.value=year;
    var ul=el('ul','docs');
    list.filter(function(d){return +d[K.date].slice(0,4)===year;}).forEach(function(d){
      var li=el('li'),t=el('div','dt');
      t.appendChild(el('b',null,d.title));
      t.appendChild(chips(d));
      t.appendChild(el('span','sub',(kind==='minutes'?'Meeting of ':'')+B.nice(d[K.date])+(d.file_name?' · '+d.file_name:'')));
      li.appendChild(t);li.appendChild(actions(d));
      if(openId===d.id&&d.body)li.appendChild(el('div','doctext',d.body));
      extras(d,li);ul.appendChild(li);
    });
    if(!ul.firstChild)body.appendChild(el('p','muted',K.edit?'Nothing for '+year+' yet.':'Nothing has been published for '+year+'.'));
    else body.appendChild(ul);
  }

  // ---- add / edit ----
  function closeForm(){editing=null;$('form-box').textContent='';$('add').disabled=false;}
  function openForm(d){
    say('');confirmId=approveId=null;draw();
    editing=d||null;
    var box=$('form-box');box.textContent='';
    var f=el('form','bform');f.noValidate=true;
    f.appendChild(el('h2',null,(d?'Edit ':'Add ')+(d?(kind==='agenda'?'the agenda':'the '+K.one):(kind==='agenda'?'an agenda':kind==='minutes'?'minutes':'a financial report'))));
    function field(label,input){var l=el('label',null,label);l.appendChild(input);f.appendChild(l);return input;}
    var date,title,text,file,mode;
    if(kind==='reports'){
      date=el('input','field');date.type='date';date.value=d?d.report_date:B.today();field('Report date',date);
    }else{
      var taken={};rows.forEach(function(x){if(!d||x.id!==d.id)taken[x.meeting_date]=1;});
      var opts=meetings.filter(function(m){return !taken[m.date];});
      if(d&&!meeting(d.meeting_date))opts=[{date:d.meeting_date,time:'',place:'no longer on the calendar'}].concat(opts);
      if(!opts.length){
        f.appendChild(el('p',null,meetings.length?'Every board meeting on the calendar already has '+(kind==='agenda'?'an agenda':'minutes')+'.':'There are no board meetings on the President’s Calendar yet.'));
        if(can.agenda){var go=el('a','nbtn','Open the President’s Calendar');go.href='calendar-manage.html?cal=board';f.appendChild(go);}
        else f.appendChild(el('p','muted','Ask the President to add the meeting to the calendar.'));
        var r0=el('div','saverow');r0.appendChild(btn('Close','btn-cancel',closeForm));f.appendChild(r0);
        box.appendChild(f);$('add').disabled=true;f.scrollIntoView({block:'nearest'});return;
      }
      date=el('select','field');
      opts.forEach(function(m){var o=el('option',null,B.meetingLabel(m));o.value=m.date;date.appendChild(o);});
      // New agenda: the next meeting coming up. New minutes: the latest meeting held.
      var today=B.today(),def;
      if(d)def=d.meeting_date;
      else if(kind==='agenda'){var up=opts.filter(function(m){return m.date>=today;});def=(up.length?up[up.length-1]:opts[0]).date;}
      else{var held=opts.filter(function(m){return m.date<=today;});def=(held.length?held[0]:opts[opts.length-1]).date;}
      date.value=def;field('Meeting (from the President’s Calendar)',date);
    }
    if(kind!=='agenda'){title=el('input','field');title.maxLength=150;title.value=d?d.title:(kind==='minutes'?'Board meeting minutes':'');field('Title',title);}
    // Agendas are typed or uploaded as a PDF. Minutes and reports are always uploaded.
    var cur=d&&d.file_name?' Current file: '+d.file_name+'.':'';
    var textwrap,filewrap,note;
    if(kind==='agenda'){
      var set=el('fieldset','bchoice');set.appendChild(el('legend',null,'How would you like to add it?'));
      var start=d&&d.file_path&&!d.body?'pdf':'type';
      var radios=[['type','Type it'],['pdf','Upload a PDF']].map(function(o){
        var l=el('label','check'),r=el('input');r.type='radio';r.name='agmode';r.value=o[0];r.checked=o[0]===start;
        r.onchange=function(){mode=o[0];swap();};
        l.appendChild(r);l.appendChild(document.createTextNode(o[1]));set.appendChild(l);return r;
      });
      f.appendChild(set);mode=start;
      textwrap=el('div');text=el('textarea','field');text.maxLength=10000;text.value=d?d.body:'';
      var tl=el('label',null,'Agenda items, one per line');tl.appendChild(text);textwrap.appendChild(tl);
      if(d&&d.file_name)textwrap.appendChild(el('p','sub','Saving a typed agenda removes the file '+d.file_name+'.'));
      f.appendChild(textwrap);
    }
    filewrap=el('div');file=el('input','field');file.type='file';
    file.accept=kind==='agenda'?'.pdf,application/pdf':Object.keys(B.TYPES).map(function(x){return '.'+x;}).join(',');
    var fl=el('label',null,kind==='agenda'?(d&&d.file_path?'Replace the PDF (optional)':'PDF file'):(d&&d.file_path?'Replace the file (optional)':'File'));
    fl.appendChild(file);filewrap.appendChild(fl);
    filewrap.appendChild(el('p','sub','PDF only, up to 25 MB. In Word or Excel use Save As and choose PDF.'+cur));
    if(d&&d.body&&kind!=='reports'){
      note=el('p','sub',kind==='agenda'?'Saving a PDF replaces the typed items.':'Saving replaces the typed minutes with the uploaded file.');filewrap.appendChild(note);
    }
    f.appendChild(filewrap);
    function swap(){textwrap.classList.toggle('hidden',mode!=='type');filewrap.classList.toggle('hidden',mode!=='pdf');}
    if(kind==='agenda')swap();
    if(d&&d.approved_on)f.appendChild(el('p','msg err','This is marked approved. Saving a change removes the approval.'));
    if(!d)f.appendChild(el('p','sub','It is saved as a draft until you publish it.'));
    var err=el('p','msg err hidden');err.setAttribute('role','alert');f.appendChild(err);
    var row=el('div','saverow'),save=el('button','btn-save','Save');save.type='submit';row.appendChild(save);
    row.appendChild(btn('Cancel','btn-cancel',function(){closeForm();$('add').focus();}));f.appendChild(row);
    function bad(t){err.textContent=t;err.classList.remove('hidden');save.disabled=false;busy=false;}
    f.onsubmit=function(e){
      e.preventDefault();if(busy)return;err.classList.add('hidden');
      var up=file.files[0],rec={};
      rec[K.date]=date.value;
      if(!rec[K.date]){bad('Choose a date.');return;}
      if(title){rec.title=title.value.trim();if(!rec.title){bad('Enter a title.');return;}}
      var typed=kind==='agenda'&&mode==='type';
      if(typed){up=null;rec.body=text.value.trim();if(!rec.body){bad('Enter the agenda items.');return;}}
      if(up){
        if(kind==='agenda'&&B.ext(up.name)!=='pdf'){bad('Choose a PDF file.');return;}
        if(!B.TYPES[B.ext(up.name)]){bad('Only PDF files can be added. In Word or Excel use Save As and choose PDF.');return;}
        if(up.size>B.MAX){bad('That file is larger than 25 MB. Please make it smaller and try again.');return;}
      }
      if(!typed&&!up&&!(d&&d.file_path)){bad(kind==='agenda'?'Choose the agenda PDF.':kind==='minutes'?'Choose the minutes file.':'Choose the report file.');return;}
      // A file replaces anything typed earlier.
      if(!typed&&kind!=='reports')rec.body='';
      var drop=typed&&!!(d&&d.file_path);
      busy=true;save.disabled=true;
      var path=null;
      var first=Promise.resolve();
      if(up){
        path=B.path(K.folder,up);
        first=sb.storage.from(B.BUCKET).upload(path,up,{contentType:B.TYPES[B.ext(up.name)]}).then(function(r){
          if(r.error){path=null;throw r.error;}
          rec.file_path=path;rec.file_name=up.name.slice(-200);rec.size_bytes=up.size;
        });
      }else if(drop){rec.file_path=null;rec.file_name=null;rec.size_bytes=null;}
      first.then(function(){
        return d?sb.from(K.table).update(rec).eq('id',d.id).select('id'):sb.from(K.table).insert(rec).select('id');
      }).then(function(r){
        if(r.error)throw r.error;
        if(!r.data||!r.data.length)throw new Error('not saved');
        if(d&&d.file_path&&(path||drop))sb.storage.from(B.BUCKET).remove([d.file_path]);
        busy=false;pick=r.data[0].id;year=+rec[K.date].slice(0,4);openId=null;closeForm();
        changed(d?'Changes saved.':'Saved as a draft. Press Publish when the Board should see it.');
      }).catch(function(x){
        if(path)sb.storage.from(B.BUCKET).remove([path]);
        bad(x&&x.code==='23505'?'There is already one for that meeting. Edit that one instead.':'That did not save. Check the connection and try again.');
      });
    };
    box.appendChild(f);$('add').disabled=true;f.scrollIntoView({block:'nearest'});
    date.focus({preventScroll:true});
  }
  $('add').textContent=K.add;
  $('add').onclick=function(){openForm(null);};
  if(kind==='agenda')$('pick').onchange=function(){pick=this.value;closeForm();confirmId=null;say('');draw();};
  else $('year').onchange=function(){year=+this.value;confirmId=approveId=openId=null;draw();};
  load();
};
