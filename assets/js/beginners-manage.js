// Beginner Class Coordinator page. Requires auth.js, beginners.js and shell.js first.
QGPCShell.start({need:function(c){return c.isAdmin||c.has('beginner_class_coordinator');}},function(){
  var $=function(i){return document.getElementById(i)},K=QGPCClass,el=K.el,btn=K.btn,safe=K.safe,sb=QGPC.sb;
  var people=[],days=[],mats=[],info=null,editDay=null,loaded=false;
  var COLS='id,name,phone,email,status,member_id,ended_on,access_until,accepted_email_at,email_error,created_at';
  var WORD={pending:'Waiting',accepted:'Accepted',waitlist:'Waitlist'};

  function say(t,bad){var s=$('status');s.textContent=t||'';s.className='msg '+(bad?'err':'ok')+(t?'':' hidden');if(t)s.scrollIntoView({block:'nearest'});}
  function why(r){return r.error&&r.error.code==='P0001'?r.error.message:'That did not save. Please try again.';}

  // ---- one view at a time, chosen by the address, so the back button works ----
  var VIEWS=['registrations','roster','new','details','calendar','materials'];
  function route(){
    var v=location.hash.slice(1);if(VIEWS.indexOf(v)<0)v='';
    $('v-home').classList.toggle('hidden',!!v);$('tilecard').classList.toggle('hidden',!!v);$('v-back').classList.toggle('hidden',!v);
    VIEWS.forEach(function(k){$('v-'+k).classList.toggle('hidden',k!==v);});
    say('');window.scrollTo(0,0);
  }
  window.addEventListener('hashchange',route);route();

  function load(){
    return Promise.all([safe(sb.from('class_students').select(COLS).is('ended_on',null).order('created_at')),
      safe(sb.from('class_sessions').select('*').order('class_on')),
      safe(sb.from('class_materials').select('*').eq('removed',false).order('created_at')),
      safe(sb.from('class_info').select('*').limit(1))]).then(function(r){
      if(r.some(function(x){return x.error;})){say('Some of the class information could not be loaded. Please reload the page.',true);return;}
      people=r[0].data||[];days=r[1].data||[];mats=r[2].data||[];info=(r[3].data||[])[0]||{};
      drawPeople();drawDays();drawMats();drawTile();
      if(!loaded){loaded=true;$('d-desc').value=info.description||'';$('d-time').value=info.time_text||'';$('d-loc').value=info.location||'';$('d-size').value=info.class_size;$('d-wsize').value=info.waitlist_size;}
    });
  }
  function count(s){return people.filter(function(p){return p.status===s;}).length;}
  function over(){return days.length&&days[days.length-1].class_on<K.today();}

  // ---- the class tile switch ----
  function drawTile(){
    var on=!!info.show_tile,full=count('accepted')+count('pending')>=info.class_size&&count('waitlist')>=info.waitlist_size;
    $('tl-note').textContent=!on?'Turned off. Only people already signed up see it.':
      over()?'Turned on, but the last class date has passed, so only people signed up see it.':
      full?'Turned on, but the class and waitlist are full, so only people signed up see it.':'Turned on. Everyone sees it.';
    var b=$('tl-btn');b.disabled=false;b.textContent=on?'Turn the tile off':'Show the tile';b.className='ob'+(on?'':' fill');
  }
  $('tl-btn').onclick=function(){
    var on=!info.show_tile;this.disabled=true;
    safe(sb.from('class_info').update({show_tile:on}).eq('id',1).select('id')).then(function(r){
      if(r.error||!(r.data||[]).length){$('tl-btn').disabled=false;say('That did not save. Please try again.',true);return;}
      load().then(function(){say(on?'The class tile is turned on.':'The class tile is turned off.');});
    });
  };

  // ---- registrations ----
  function sendEmail(p){
    say('Sending the email to '+p.name+'\u2026');
    return safe(sb.functions.invoke('send-class-accepted',{body:{student_id:p.id}})).then(function(r){
      var ok=!r.error&&r.data&&r.data.ok;
      return load().then(function(){say(ok?p.name+' is accepted and the email was sent.':p.name+' is accepted, but the email was not sent. Use "Send email again".',!ok);});
    });
  }
  function setStatus(p,status,b){
    b.disabled=true;
    safe(sb.rpc('class_set_status',{p_id:p.id,p_status:status})).then(function(r){
      if(r.error){b.disabled=false;say(why(r),true);return;}
      if(status==='accepted'){p.status='accepted';return sendEmail(p);}
      return load().then(function(){say(p.name+' is now on the waitlist.');});
    });
  }
  function drawPeople(){
    var n=count('pending'),b=$('badge');b.textContent=n;b.classList.toggle('hidden',!n);
    $('reg-sum').textContent=(count('accepted')+n)+' of '+info.class_size+' places taken \u00B7 '+count('waitlist')+' of '+info.waitlist_size+' on the waitlist';
    var box=$('regs');box.textContent='';
    if(!people.length)box.appendChild(el('p','muted','Nobody has signed up yet.'));
    ['pending','accepted','waitlist'].forEach(function(s){
      people.filter(function(p){return p.status===s;}).forEach(function(p){
        var row=el('div','frow'),t=el('span','n');
        t.appendChild(el('b',null,p.name));t.appendChild(el('small',null,[p.phone,p.email,p.member_id?'Guild member':''].filter(Boolean).join(' \u00B7 ')));
        if(p.status==='accepted'&&p.email_error)t.appendChild(el('small',null,'Email not sent: '+p.email_error));
        row.appendChild(t);
        row.appendChild(el('span','chip '+(s==='accepted'?'blue':'rust'),WORD[s]));
        var a=el('span','acts');
        if(s!=='accepted')a.appendChild(btn('Accept','ob fill',function(){setStatus(p,'accepted',this);},'Accept '+p.name));
        if(s==='pending')a.appendChild(btn('Waitlist','ob',function(){setStatus(p,'waitlist',this);},'Move '+p.name+' to the waitlist'));
        if(s==='accepted')a.appendChild(btn('Send email again','ob',function(){this.disabled=true;sendEmail(p);},'Send the acceptance email again to '+p.name));
        a.appendChild(btn('Remove','ob warn',function(){
          if(!confirm('Remove '+p.name+' from the class?'+(p.status==='accepted'?' They will lose access to the class materials.':'')))return;
          safe(sb.rpc('class_remove',{p_id:p.id})).then(function(r){if(r.error){say(why(r),true);return;}load().then(function(){say(p.name+' was removed.');});});
        },'Remove '+p.name));
        row.appendChild(a);box.appendChild(row);
      });
    });
    var full=count('accepted')+n>=info.class_size&&count('waitlist')>=info.waitlist_size,no=over()?'The last class date has passed, so no one else can be added.':full?'The class and waitlist are full.':'';
    $('ad-open').disabled=!!no;$('ad-note').textContent=no;$('ad-note').classList.toggle('hidden',!no);if(no)$('addp').classList.add('hidden');
    drawRoster();
  }
  $('ad-open').onclick=function(){$('addp').classList.toggle('hidden');if(!$('addp').classList.contains('hidden'))$('ad-nm').focus();};
  $('addp').addEventListener('submit',function(e){
    e.preventDefault();
    var n=$('ad-nm').value.trim(),p=$('ad-ph').value.trim(),m=$('ad-em').value.trim();
    if(!n||!p||!/^[^@\s]+@[^@\s]+\.[^@\s]+$/.test(m)){say('Please give a name, a phone number and a valid email address.',true);return;}
    var go=this.querySelector('.btn-save');go.disabled=true;
    safe(sb.rpc('class_add_person',{p_name:n,p_phone:p,p_email:m})).then(function(r){
      go.disabled=false;
      if(r.error){say(why(r),true);return;}
      $('addp').reset();$('addp').classList.add('hidden');
      if(r.data.status==='accepted'){sendEmail({id:r.data.id,name:n});return;}
      load().then(function(){say(n+' was added to the waitlist.');});
    });
  });

  // ---- roster ----
  function listed(){
    var order=function(s){return people.filter(function(p){return p.status===s;}).sort(function(a,b){return a.name.localeCompare(b.name);});};
    return order('accepted').concat(order('waitlist'));
  }
  function table(){
    var t=el('table','rtab'),h=el('tr');['Name','Phone','Email','Status'].forEach(function(x){var th=el('th',null,x);th.scope='col';h.appendChild(th);});t.appendChild(h);
    listed().forEach(function(p){var tr=el('tr');[p.name,p.phone,p.email,p.status==='accepted'?'In class':'Waitlist'].forEach(function(x){tr.appendChild(el('td',null,x));});t.appendChild(tr);});
    return t;
  }
  function drawRoster(){
    var box=$('roster');box.textContent='';var n=listed().length;
    $('ros-dl').disabled=$('ros-pr').disabled=!n;
    if(!n){box.appendChild(el('p','muted','Nobody is accepted or on the waitlist yet.'));return;}
    var w=el('div','rwrap');w.appendChild(table());box.appendChild(w);
  }
  $('ros-dl').onclick=function(){
    var q=function(v){v=String(v||'');if(/^[=+\-@\t\r]/.test(v))v="'"+v;return '"'+v.replace(/"/g,'""')+'"';};
    var csv=[['Name','Phone','Email','Status']].concat(listed().map(function(p){return [p.name,p.phone,p.email,p.status==='accepted'?'In class':'Waitlist'];}))
      .map(function(r){return r.map(q).join(',');}).join('\r\n');
    var a=el('a'),u=URL.createObjectURL(new Blob(['\ufeff'+csv],{type:'text/csv;charset=utf-8'}));a.href=u;a.download='Beginners class roster '+K.today()+'.csv';
    document.body.appendChild(a);a.click();a.remove();setTimeout(function(){URL.revokeObjectURL(u);},5000);
  };
  $('ros-pr').onclick=function(){K.printOnly('Beginner\u2019s Piecing Class roster',table());};

  // ---- details ----
  $('det').addEventListener('submit',function(e){
    e.preventDefault();
    var go=this.querySelector('.btn-save');go.disabled=true;
    safe(sb.from('class_info').update({description:$('d-desc').value.trim(),time_text:$('d-time').value.trim(),location:$('d-loc').value.trim(),
      class_size:+$('d-size').value,waitlist_size:+$('d-wsize').value}).eq('id',1).select('id')).then(function(r){
      go.disabled=false;
      if(r.error||!(r.data||[]).length){say('That did not save. Please try again.',true);return;}
      load().then(function(){say('The class details are saved.');});
    });
  });

  // ---- calendar ----
  function resetDay(){editDay=null;$('addc').reset();$('k-go').textContent='Add date';$('k-cancel').classList.add('hidden');}
  $('k-cancel').onclick=resetDay;
  $('addc').addEventListener('submit',function(e){
    e.preventDefault();
    var d=$('k-date').value,t=$('k-topic').value.trim();
    if(!d||!t){say('Please give both the date and the topic.',true);return;}
    var row={class_on:d,topic:t},id=editDay;$('k-go').disabled=true;
    safe(id?sb.from('class_sessions').update(row).eq('id',id).select('id'):sb.from('class_sessions').insert(row).select('id')).then(function(r){
      $('k-go').disabled=false;
      if(r.error){say(r.error.code==='23505'?'That date is already on the class calendar.':'That did not save. Please try again.',true);return;}
      resetDay();load().then(function(){say(id?'The date was changed.':'The date was added.');});
    });
  });
  function drawDays(){
    var box=$('klist');box.textContent='';
    if(!days.length)box.appendChild(el('p','muted','No class dates yet.'));
    days.forEach(function(d){
      var row=el('div','frow'),t=el('span','n');t.appendChild(el('b',null,d.topic));t.appendChild(el('small',null,K.long(d.class_on)));row.appendChild(t);
      var a=el('span','acts');
      a.appendChild(btn('Change','ob',function(){editDay=d.id;$('k-date').value=d.class_on;$('k-topic').value=d.topic;$('k-go').textContent='Save change';$('k-cancel').classList.remove('hidden');$('k-topic').focus();},'Change '+K.nice(d.class_on)));
      a.appendChild(btn('Remove','ob warn',function(){
        if(!confirm('Remove '+K.long(d.class_on)+' from the class calendar?'))return;
        safe(sb.from('class_sessions').delete().eq('id',d.id).select('id')).then(function(r){if(r.error){say('That did not save. Please try again.',true);return;}resetDay();load().then(function(){say('The date was removed.');});});
      },'Remove '+K.nice(d.class_on)));
      row.appendChild(a);box.appendChild(row);
    });
  }

  // ---- materials ----
  var TYPES={pdf:'application/pdf',jpg:'image/jpeg',jpeg:'image/jpeg',png:'image/png'};
  $('addm').addEventListener('submit',function(e){
    e.preventDefault();
    var f=$('m-file').files[0],name=$('m-name').value.trim(),ext=f?f.name.split('.').pop().toLowerCase():'';
    if(!name){say('Please give the file a name.',true);return;}
    if(!f||!TYPES[ext]){say('Please choose a PDF, JPG or PNG file.',true);return;}
    if(f.size>20*1024*1024){say('That file is over 20 MB. Please choose a smaller one.',true);return;}
    var path=Date.now().toString(36)+Math.random().toString(36).slice(2,8)+'.'+ext;
    $('m-go').disabled=true;say('Adding '+name+'\u2026');
    var fail=function(){$('m-go').disabled=false;say('The file was not added. Please try again.',true);};
    safe(sb.storage.from(K.BUCKET).upload(path,f,{contentType:TYPES[ext],upsert:false})).then(function(u){
      if(u.error){fail();return;}
      return safe(sb.from('class_materials').insert({kind:$('m-kind').value,name:name,path:path}).select('id')).then(function(r){
        if(r.error){safe(sb.storage.from(K.BUCKET).remove([path]));fail();return;}
        $('m-go').disabled=false;$('addm').reset();load().then(function(){say(name+' was added.');});
      });
    });
  });
  function drawMats(){
    var box=$('mlist');box.textContent='';
    if(!mats.length)box.appendChild(el('p','muted','Nothing has been added yet.'));
    mats.forEach(function(m){
      var row=K.fileRow(m,false,function(t){say(t,!!t);},true);
      row.querySelector('.acts').appendChild(btn('Remove','ob warn',function(){
        if(!confirm('Remove "'+m.name+'"?'))return;
        safe(sb.rpc('class_remove_material',{p_id:m.id})).then(function(r){
          if(r.error){say(why(r),true);return;}
          // no path back means a past class still uses the file, so it stays in storage
          var gone=r.data?safe(sb.storage.from(K.BUCKET).remove([r.data])):Promise.resolve();
          gone.then(load).then(function(){say(m.name+' was removed.');});
        });
      },'Remove '+m.name));
      box.appendChild(row);
    });
  }

  // ---- start a new class ----
  $('newf').addEventListener('submit',function(e){
    e.preventDefault();
    var t=$('n-teach').value.trim();
    if(!t){say('Please type the name of the teacher or teachers.',true);return;}
    var waiting=people.filter(function(p){return p.status!=='accepted';}).length;
    if(!confirm('Start a new class?\n\nThe current class is saved to the library, and the student list and class dates are cleared.'+(waiting?'\n\n'+waiting+' sign-up(s) still waiting or on the waitlist will be removed.':'')))return;
    var go=this.querySelector('.btn-save');go.disabled=true;
    safe(sb.rpc('class_start_new',{p_teachers:t})).then(function(r){
      go.disabled=false;
      if(r.error){say(why(r),true);return;}
      $('newf').reset();load().then(function(){location.hash='';setTimeout(function(){say('The class was saved to the library. You can set up the next one now.');},50);});
    });
  });

  load();
});
