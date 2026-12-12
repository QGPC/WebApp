// The Reference Library (library.html, library-manage.html). The rules that count are in the database
// (supabase/107-reference-library.sql); this only decides what the pages show. Requires auth.js, board.js.
(function(){
  var MONTHS=['January','February','March','April','May','June','July','August','September','October','November','December'];
  var L=window.QGPCLib={
    BUCKET:'library-files',BOARD_BUCKET:'board-files',
    MAX:25*1024*1024,
    AUD:{'public':'Public','members':'Members only','board':'Board only'},
    HOW:['Board vote','Membership vote','Officer decision','Other'],
    el:function(t,cls,txt){var e=document.createElement(t);if(cls)e.className=cls;if(txt!=null)e.textContent=txt;return e;},
    nice:function(d){if(!d)return '';var p=String(d).slice(0,10).split('-');return MONTHS[+p[1]-1]+' '+(+p[2])+', '+p[0];},
    today:function(){return new Intl.DateTimeFormat('en-CA',{timeZone:'America/Chicago',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());},
    ext:function(n){var m=/\.([A-Za-z0-9]+)$/.exec(n||'');return m?m[1].toLowerCase():'';},
    okFile:function(n){return /\.(pdf|jpe?g|png)$/i.test(n||'');},
    mime:function(n){var e=L.ext(n);return e==='pdf'?'application/pdf':e==='png'?'image/png':'image/jpeg';},
    mb:function(b){return b>=1048576?(Math.round(b/104857.6)/10)+' MB':Math.max(1,Math.round(b/1024))+' KB';},
    path:function(file){
      var id=(window.crypto&&crypto.randomUUID)?crypto.randomUUID():(Date.now().toString(16)+Math.random().toString(16).slice(2));
      var safe=String(file.name).replace(/\.[^.]*$/,'').replace(/[^A-Za-z0-9._-]+/g,'-').replace(/^-+|-+$/g,'').slice(0,60)||'file';
      return 'docs/'+id+'-'+safe+'.'+L.ext(file.name);
    },
    // Who is looking: visitor, or a signed-in person with the roles the site is showing them as.
    ctx:function(){
      return QGPC.session().then(function(s){
        var v={signedIn:false,full:false,staff:false,approver:false,board:false,roles:[],has:function(){return false;},isAdmin:false,member:null};
        if(!s)return v;
        return QGPC.me().then(function(me){
          var m=me&&me.member;if(!m)return v;
          var a=QGPC.acting(me.held);
          var c={signedIn:true,member:m,roles:a.roles,has:a.has,isAdmin:a.isAdmin,full:a.isAdmin||m.status==='active'||m.status==='grace'};
          c.staff=c.full&&(a.isAdmin||a.has('librarian'));
          c.approver=c.staff||(c.full&&(a.has('secretary')||a.has('vice_president')));
          c.board=!!(window.QGPCBoard&&QGPCBoard.can(c).board);
          c.name=m.first_name+' '+m.last_name;
          return c;
        });
      }).catch(function(){return {signedIn:false,full:false,staff:false,approver:false,board:false,roles:[],has:function(){return false;}};});
    },
    // Everything this person may see: categories, types, documents with their versions, and the Board's approved
    // minutes and financial reports (kept in the Board section, shown here as they are, never copied).
    load:function(c){
      var sb=QGPC.sb,q=function(t,sel,ord){var x=sb.from(t).select(sel);(ord||[]).forEach(function(o){x=x.order(o);});return x;};
      var jobs=[q('lib_categories','*',['sort_order','name']),q('lib_types','*',['sort_order','name']),q('lib_documents','*',['title']),q('lib_versions','*',['created_at'])];
      if(c.full){
        jobs.push(sb.from('board_minutes').select('id,title,meeting_date,body,file_path,file_name,size_bytes,status,approved_on,approved_by_name').order('meeting_date',{ascending:false}));
        jobs.push(sb.from('board_reports').select('id,title,report_date,file_path,file_name,size_bytes,status,approved_on,approved_by_name').order('report_date',{ascending:false}));
      }
      return Promise.all(jobs).then(function(r){
        r.slice(0,4).forEach(function(x){if(x.error)throw x.error;});
        var M={cats:r[0].data||[],types:r[1].data||[],docs:r[2].data||[],vers:r[3].data||[],live:[]};
        M.docs.forEach(function(d){d.versions=M.vers.filter(function(v){return v.document_id===d.id;});});
        function liveOf(src,rows,dateKey,prefix){
          var t=M.types.filter(function(x){return x.live_source===src;})[0];if(!t)return;
          (rows||[]).forEach(function(x){
            M.live.push({id:prefix+x.id,live:src,rid:x.id,category_id:t.category_id,type_id:t.id,title:x.title,description:'',topics:[],audience:'members',
              doc_year:+String(x[dateKey]).slice(0,4),date:x[dateKey],body:x.body||'',archived:false,
              versions:[{id:x.id,status:x.approved_on?'approved':'draft',label:'',file_path:x.file_path,file_name:x.file_name,size_bytes:x.size_bytes,
                approved_on:x.approved_on,approved_how:x.approved_on?'Board approval':null,approved_by_name:x.approved_by_name,created_at:x[dateKey]}]});
          });
        }
        if(c.full){
          if(r[4]&&!r[4].error)liveOf('board_minutes',r[4].data,'meeting_date','bm:');
          if(r[5]&&!r[5].error)liveOf('board_reports',r[5].data,'report_date','br:');
        }
        M.all=M.docs.concat(M.live);
        return M;
      });
    },
    cat:function(M,id){return M.cats.filter(function(x){return x.id===id;})[0];},
    type:function(M,id){return M.types.filter(function(x){return x.id===id;})[0];},
    doc:function(M,id){return M.all.filter(function(x){return x.id===id;})[0];},
    current:function(d){return d.versions.filter(function(v){return v.status==='approved';})[0]||null;},
    drafts:function(d){return d.versions.filter(function(v){return v.status==='draft';});},
    // the date shown as "Updated"
    updated:function(d){
      var best=(d.updated_at||d.date||'').slice(0,10);
      d.versions.forEach(function(v){var x=(v.approved_on||'').slice(0,10);if(x>best)best=x;});
      return best;
    },
    matches:function(M,d,q){
      var t=L.type(M,d.type_id),c=L.cat(M,d.category_id);
      var hay=[d.title,d.description,(d.topics||[]).join(' '),t&&t.name,c&&c.name,d.doc_year].join(' ').toLowerCase();
      return q.toLowerCase().split(/\s+/).filter(Boolean).every(function(w){return hay.indexOf(w)>=0;});
    },
    // Open or download a stored file (signed link that works for a few minutes).
    fetchFile:function(bucket,path,name,download){
      var w=download?null:window.open('','_blank');
      return QGPC.sb.storage.from(bucket).createSignedUrl(path,600,download?{download:name}:undefined).then(function(r){
        if(r.error||!r.data||!r.data.signedUrl)throw r.error||new Error('no link');
        if(w)w.location.href=r.data.signedUrl;else location.href=r.data.signedUrl;
      }).catch(function(e){if(w)w.close();throw e;});
    },
    // Upload one file and add it as a version. Resolves to the new version id.
    addFile:function(docId,file,label,note,mode){
      var sb=QGPC.sb,path=L.path(file);
      if(!L.okFile(file.name))return Promise.reject(new Error('Only PDF and picture (JPG, PNG) files can be added.'));
      if(file.size>L.MAX)return Promise.reject(new Error('That file is over 25 MB.'));
      return sb.storage.from(L.BUCKET).upload(path,file,{contentType:L.mime(file.name)}).then(function(u){
        if(u.error)throw u.error;
        return sb.rpc('lib_add_version',{p_doc:docId,p_label:label||'',p_path:path,p_name:file.name,p_size:file.size,p_note:note||'',p_mode:mode||'draft'}).then(function(r){
          if(r.error){sb.storage.from(L.BUCKET).remove([path]);throw r.error;}
          return r.data;
        });
      });
    },
    errText:function(e){return (e&&e.message&&(e.code==='P0001'||/^(Only|Choose|Enter|That|Governance|The approval)/.test(e.message)))?e.message:'That did not save. Please check the connection and try again.';}
  };
})();
