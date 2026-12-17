// The Reference Library (library.html, library-manage.html). The rules that count are in the database
// (supabase/107-reference-library.sql); this only decides what the pages show. Requires auth.js, board.js.
(function(){
  var MONTHS=['January','February','March','April','May','June','July','August','September','October','November','December'];
  var L=window.QGPCLib={
    BUCKET:'library-files',BOARD_BUCKET:'board-files',NEWS_BUCKET:'newsletters',MONTHS:['January','February','March','April','May','June','July','August','September','October','November','December'],
    MAX:25*1024*1024,
    AUD:{'public':'Public','members':'Members only','board':'Board only','committee':'Committee only'},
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
      if(c.full){
        jobs.push(sb.from('role_history').select('id,year,role_label,first_name,last_name,note').order('year',{ascending:false}));
        jobs.push(sb.from('auction_notes').select('id,year,entry_date,title,body,author_name').order('entry_date',{ascending:false}));
        jobs.push(sb.from('auction_note_files').select('id,note_id,year,file_path,file_name,size_bytes'));
        jobs.push(sb.from('auction_note_status').select('year,final_at,final_name'));
        jobs.push(sb.from('newsletters').select('id,year,month,pdf_path,file_name,size_bytes,published_at').eq('status','published').order('year',{ascending:false}).order('month',{ascending:false}));
        // Guild assets: Board members, the Asset Manager and Administrators (the database says the same)
        jobs.push((c.board||c.isAdmin)?sb.from('assets').select('*').order('asset_name').order('asset_number'):Promise.resolve({data:[]}));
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
        M.roleRows=[];M.assetRows=[];M.notes=[];M.noteFiles=[];M.noteStatus=[];
        if(c.full){
          if(r[6]&&!r[6].error)M.roleRows=r[6].data||[];
          if(r[7]&&!r[7].error)M.notes=r[7].data||[];
          if(r[8]&&!r[8].error)M.noteFiles=r[8].data||[];
          if(r[9]&&!r[9].error)M.noteStatus=r[9].data||[];
          var nt=M.types.filter(function(x){return x.live_source==='newsletters';})[0];
          if(nt&&r[10]&&!r[10].error)(r[10].data||[]).forEach(function(n){
            var mo=L.MONTHS[n.month-1]+' '+n.year,dt=n.year+'-'+(n.month<10?'0':'')+n.month+'-01';
            M.live.push({id:'nl:'+n.id,live:'newsletters',rid:n.id,category_id:nt.category_id,type_id:nt.id,title:mo+' Newsletter',description:'',topics:['newsletter'],audience:'members',
              doc_year:n.year,date:dt,body:'',archived:false,
              versions:[{id:n.id,status:'approved',label:'',file_path:n.pdf_path,file_name:n.file_name,size_bytes:n.size_bytes,approved_on:(n.published_at||dt).slice(0,10),approved_how:'Published',created_at:dt}]});
          });
          M.assetRows=(r[11]&&!r[11].error)?(r[11].data||[]):[];
          var gt=M.types.filter(function(x){return x.live_source==='assets';})[0];
          if(gt&&(c.board||c.isAdmin)&&r[11]&&!r[11].error){
            var ad=M.assetRows.map(function(x){return (x.updated_at||'').slice(0,10);}).sort().pop()||L.today();
            M.live.push({id:'ga',live:'assets',category_id:gt.category_id,type_id:gt.id,title:'Guild Assets',
              description:'What the Guild owns, how many, where each one is, and what became of it.',topics:['assets','inventory','property'],audience:'board',
              doc_year:+L.today().slice(0,4),date:ad,body:'',archived:false,versions:[]});
          }
          // Programs: speakers, contact details and contracts, read-only (the database decides who gets the data)
          var pt=M.types.filter(function(x){return x.live_source==='programs';})[0];
          if(pt&&(c.isAdmin||c.has('vice_president')||c.has('program_chair'))){
            M.live.push({id:'pg',live:'programs',category_id:pt.category_id,type_id:pt.id,title:'Programs',
              description:'Each month\u2019s program and workshop speakers, with contact information and contracts.',topics:['programs','speakers','workshops','contracts'],audience:'members',
              doc_year:+L.today().slice(0,4),date:L.today(),body:'',archived:false,versions:[]});
          }
          var rt=M.types.filter(function(x){return x.live_source==='role_history';})[0];
          if(rt&&M.roleRows.length){
            var yrs=M.roleRows.map(function(x){return x.year;});
            M.live.push({id:'rh',live:'role_history',category_id:rt.category_id,type_id:rt.id,title:'Board Role History',
              description:'Who held each Board role, year by year.',topics:['board','officers','roles','history'],audience:'members',
              doc_year:Math.max.apply(null,yrs),date:String(Math.max.apply(null,yrs))+'-12-31',body:'',archived:false,versions:[]});
          }
          var at=M.types.filter(function(x){return x.name==='Auctions'&&x.category_id===(M.cats.filter(function(k){return k.name==='Events';})[0]||{}).id;})[0];
          if(at){
            var years={};M.notes.forEach(function(n){years[n.year]=1;});
            Object.keys(years).forEach(function(y){
              var fin=M.noteStatus.some(function(x){return x.year===+y;}),latest=M.notes.filter(function(n){return n.year===+y;}).map(function(n){return n.entry_date;}).sort().pop();
              M.live.push({id:'an:'+y,live:'auction_notes',year:+y,category_id:at.category_id,type_id:at.id,title:y+' Auction: Committee Notes',
                description:fin?'Final notes from the auction committee.':'Working notes. Only the auction committee can see these.',
                topics:['auction','committee','notes'],audience:fin?'members':'committee',doc_year:+y,date:latest,body:'',archived:false,final:fin,versions:[]});
            });
          }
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
        var call=mode==='earlier'?sb.rpc('lib_add_earlier',{p_doc:docId,p_label:label||'',p_path:path,p_name:file.name,p_size:file.size,p_note:note||''})
          :sb.rpc('lib_add_version',{p_doc:docId,p_label:label||'',p_path:path,p_name:file.name,p_size:file.size,p_note:note||'',p_mode:mode||'draft'});
        return call.then(function(r){
          if(r.error){sb.storage.from(L.BUCKET).remove([path]);throw r.error;}
          return r.data;
        });
      });
    },
    errText:function(e){return (e&&e.message&&(e.code==='P0001'||/^(Only|Choose|Enter|That|Governance|The approval)/.test(e.message)))?e.message:'That did not save. Please check the connection and try again.';}
  };
})();
