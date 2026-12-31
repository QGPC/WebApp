// Beginner's Piecing Class: shared helpers. Requires supabase-js, config.js and auth.js first.
(function(){
  var sb=QGPC.sb,BUCKET='class-materials',KEY='qgpc_class_token';
  var MON=['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'],DW=['Sun','Mon','Tue','Wed','Thu','Fri','Sat'];
  var safe=function(p){return Promise.resolve(p).then(function(r){return r;},function(){return {error:{message:'offline'}};});};
  function el(tag,cls,text){var e=document.createElement(tag);if(cls)e.className=cls;if(text!==undefined&&text!==null)e.textContent=text;return e;}
  function btn(text,cls,fn,label){var b=el('button',cls,text);b.type='button';if(label)b.setAttribute('aria-label',label);b.onclick=fn;return b;}
  function day(d){return new Date(d+'T12:00:00');}
  function nice(d){var x=day(d);return MON[x.getMonth()]+' '+x.getDate()+', '+x.getFullYear();}
  function long(d){return DW[day(d).getDay()]+', '+nice(d);}
  function today(){return new Intl.DateTimeFormat('en-CA',{timeZone:'America/Chicago',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());}

  // The class student's sign-in (a class student is not a website account).
  var mem=null;
  function token(v){
    try{
      if(v===undefined)return localStorage.getItem(KEY)||mem;
      if(v)localStorage.setItem(KEY,v);else localStorage.removeItem(KEY);
    }catch(e){}
    mem=v||null;return mem;
  }
  // Resolves to {name, materials} when a class student is signed in, else null.
  function student(){
    var t=token();if(!t)return Promise.resolve(null);
    return safe(sb.rpc('class_student',{p_token:t})).then(function(r){
      if(r.error)return null;
      if(!r.data||!r.data.ok){token(null);return null;}
      return r.data;
    });
  }
  function signOut(){var t=token();token(null);return t?safe(sb.rpc('class_student_signout',{p_token:t})):Promise.resolve();}

  // Is the signed-in member enrolled (accepted), or managing the class?
  function me(){
    return QGPC.me().then(function(m){
      if(!m.member)return {member:null,status:null,open:false,manager:false};
      return safe(sb.rpc('class_me')).then(function(r){
        var d=r.data||{},who=QGPC.acting(m.held);
        return {member:m.member,status:d.status||null,open:!!d.open,manager:!!d.manager&&(who.isAdmin||who.has('beginner_class_coordinator'))};
      });
    });
  }

  // Class dates for the events cards and the Guild Calendar: only for accepted students, the
  // coordinator and Administrators, and only while the calendar is turned on.
  function calendarEvents(){
    return me().then(function(who){
      var mine=who.manager||(who.status==='accepted'&&who.open);
      return (mine?Promise.resolve(true):student().then(function(s){return !!s;})).then(function(ok){
        if(!ok)return null;
        return Promise.all([safe(sb.from('calendars').select('*').eq('slug','beginners-class').limit(1)),
          safe(sb.from('class_sessions').select('class_on,topic').order('class_on')),safe(sb.rpc('class_public'))]).then(function(r){
          var cal=r[0].data&&r[0].data[0];if(!cal||!cal.active||r[1].error)return null;
          var i=r[2].data||{};
          return {calendar:cal,events:(r[1].data||[]).map(function(x){
            return {id:'class-'+x.class_on,calendar_id:cal.id,starts_on:x.class_on,title:'Beginner\u2019s Piecing: '+x.topic,time_text:i.time_text||'',location:i.location||'',details:null};})};
        });
      });
    }).catch(function(){return null;});
  }

  // ---- files ----
  // f = {id, name, path}. byToken: a class student (the link comes from the class-files function).
  function fileUrl(f,byToken,download){
    var ext=(f.path.match(/\.[a-z0-9]+$/i)||[''])[0],fname=f.name.replace(/[^\p{L}\p{N} _.-]/gu,'')+ext.toLowerCase();
    if(byToken)return sb.functions.invoke('class-files',{body:{token:token(),id:f.id,download:!!download}}).then(function(r){
      if(r.error||!r.data||!r.data.url)throw new Error('no link');return r.data.url;});
    return sb.storage.from(BUCKET).createSignedUrl(f.path,600,download?{download:fname}:undefined).then(function(r){
      if(r.error||!r.data)throw r.error||new Error('no link');return r.data.signedUrl;});
  }
  function openFile(f,byToken){
    var w=window.open('','_blank');
    return fileUrl(f,byToken).then(function(u){if(w){w.opener=null;w.location.replace(u);}else location.href=u;},function(e){if(w)w.close();throw e;});
  }
  function downloadFile(f,byToken){
    return fileUrl(f,byToken,true).then(function(u){var a=el('a');a.href=u;a.rel='noopener';document.body.appendChild(a);a.click();a.remove();});
  }
  function printFile(f,byToken){
    return fileUrl(f,byToken).then(function(u){return fetch(u);}).then(function(r){if(!r.ok)throw new Error('HTTP '+r.status);return r.blob();}).then(function(b){
      var url=URL.createObjectURL(b),fr=el('iframe');fr.style.cssText='position:fixed;right:0;bottom:0;width:1px;height:1px;border:0';
      var pic=b.type.indexOf('image/')===0;
      fr.onload=function(){try{fr.contentWindow.focus();fr.contentWindow.print();}catch(e){window.open(url,'_blank');}
        setTimeout(function(){fr.remove();URL.revokeObjectURL(url);},60000);};
      if(pic)fr.srcdoc='<img src="'+url+'" style="max-width:100%;max-height:98vh">';else fr.src=url;
      document.body.appendChild(fr);
    });
  }
  // A row for one file with View, Download and Print (or only View).
  function fileRow(f,byToken,onError,viewOnly){
    var row=el('div','frow'),n=el('span','n');n.appendChild(el('b',null,f.name));n.appendChild(el('small',null,f.kind));row.appendChild(n);
    var a=el('span','acts');
    var run=function(fn){return function(){onError('');fn(f,byToken).catch(function(){onError('Could not get that file. Please try again.');});};};
    a.appendChild(btn('View','ob fill',run(openFile),'View '+f.name));
    if(!viewOnly){a.appendChild(btn('Download','ob',run(downloadFile),'Download '+f.name));a.appendChild(btn('Print','ob',run(printFile),'Print '+f.name));}
    row.appendChild(a);return row;
  }
  // Prints only what is passed in.
  function printOnly(title,node){
    var box=el('div');box.id='printbox';box.appendChild(el('h1',null,title));box.appendChild(node);
    document.body.appendChild(box);document.body.classList.add('pb');
    try{window.print();}finally{document.body.classList.remove('pb');box.remove();}
  }

  window.QGPCClass={BUCKET:BUCKET,el:el,btn:btn,safe:safe,nice:nice,long:long,today:today,token:token,student:student,signOut:signOut,
    me:me,calendarEvents:calendarEvents,openFile:openFile,fileRow:fileRow,printOnly:printOnly};
})();
