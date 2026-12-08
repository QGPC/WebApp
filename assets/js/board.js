// The Board section (board.html and the board-*.html pages). The rules that count are in the
// database (supabase/75-board.sql); this only decides what the pages show. Requires auth.js first.
(function(){
  var MONTHS=['January','February','March','April','May','June','July','August','September','October','November','December'];
  var B=window.QGPCBoard={
    BUCKET:'board-files',
    // What the file picker takes, and the type each file is stored as.
    TYPES:{pdf:'application/pdf',doc:'application/msword',docx:'application/vnd.openxmlformats-officedocument.wordprocessingml.document',
      xls:'application/vnd.ms-excel',xlsx:'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',csv:'text/csv'},
    MAX:20*1024*1024,
    el:function(t,cls,txt){var e=document.createElement(t);if(cls)e.className=cls;if(txt!=null)e.textContent=txt;return e;},
    today:function(){return new Intl.DateTimeFormat('en-CA',{timeZone:'America/Chicago',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());},
    nice:function(d){var p=String(d).slice(0,10).split('-');return MONTHS[+p[1]-1]+' '+(+p[2])+', '+p[0];},
    // What this person may do, from the roles the page is showing them as.
    can:function(c){
      var has=c.has,adm=c.isAdmin;
      var board=c.full&&(adm||c.roles.some(function(k){return k!=='superuser'&&k!=='administrator'&&k!=='bom_chair';}));
      return {board:board,
        agenda:board&&(adm||has('president')),
        secretary:board&&(adm||has('secretary')||has('vice_president')),
        reports:board&&(adm||has('treasurer')),
        todoAll:board&&(adm||has('president')||has('vice_president'))};
    },
    // Board meetings on the President's Calendar (not its "important events"), newest first, one per date.
    meetings:function(){
      var sb=QGPC.sb;
      return sb.from('calendars').select('id').eq('slug','board').limit(1).then(function(c){
        if(c.error)throw c.error;
        if(!c.data||!c.data.length)return [];
        return sb.from('events').select('starts_on,time_text,location,kind').eq('calendar_id',c.data[0].id).eq('kind','event').order('starts_on',{ascending:false}).then(function(r){
          if(r.error)throw r.error;
          var seen={},out=[];
          (r.data||[]).forEach(function(e){if(seen[e.starts_on])return;seen[e.starts_on]=1;out.push({date:e.starts_on,time:e.time_text||'',place:e.location||''});});
          return out;
        });
      });
    },
    meetingLabel:function(m){return [B.nice(m.date),m.time,m.place].filter(Boolean).join(' · ');},
    ext:function(name){var m=/\.([A-Za-z0-9]+)$/.exec(name||'');return m?m[1].toLowerCase():'';},
    path:function(folder,file){
      var id=(window.crypto&&crypto.randomUUID)?crypto.randomUUID():(Date.now().toString(16)+Math.random().toString(16).slice(2));
      var safe=String(file.name).replace(/\.[^.]*$/,'').replace(/[^A-Za-z0-9._-]+/g,'-').replace(/^-+|-+$/g,'').slice(0,60)||'file';
      return folder+'/'+id+'-'+safe+'.'+B.ext(file.name);
    },
    download:function(path,name){
      return QGPC.sb.storage.from(B.BUCKET).createSignedUrl(path,600,{download:name}).then(function(r){
        if(r.error||!r.data||!r.data.signedUrl)throw r.error||new Error('no link');
        location.href=r.data.signedUrl;
      });
    }
  };
})();
