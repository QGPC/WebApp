// Board To-Do List: shared by the member home card, the list page and My To-Do List
// (which also hold each person's own items, see supabase/73).
// Requires auth.js first.
(function(){
  var MONTHS=['January','February','March','April','May','June','July','August','September','October','November','December'];
  function el(t,cls,txt){var e=document.createElement(t);if(cls)e.className=cls;if(txt!=null)e.textContent=txt;return e;}
  function today(){return new Intl.DateTimeFormat('en-CA',{timeZone:'America/Chicago',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());}
  function nice(d){var p=d.split('-');return MONTHS[+p[1]-1].slice(0,3)+' '+(+p[2])+', '+p[0];}

  var T=window.QGPCTodos={
    ROLES:[],   // Board and committee chair roles, filled by load()
    // Group choices under "Assign to" (see supabase/66). Executive Board = sort order below 30.
    GROUPS:[
      {key:'all',label:'All',has:function(){return true;}},
      {key:'all_exec',label:'All Executive Board',has:function(r){return r.sort_order<30;}}
    ],
    // Is the task assigned to any of these role keys, by name or through a group?
    covers:function(t,keys){
      return keys.some(function(k){
        if(t.roles.indexOf(k)>-1)return true;
        return T.ROLES.some(function(r){return r.role_key===k&&T.GROUPS.some(function(g){return t.roles.indexOf(g.key)>-1&&g.has(r);});});
      });
    },
    MONTHS:MONTHS, el:el, nice:nice,
    // Home card choices: this month, or a run of 3 or 12 months starting with this one (may cross into next year).
    // -> {months:[{year,month}], label for the heading, within for "Nothing is assigned to you ..."}
    period:function(key,now){
      var n=key==='next12'?12:key==='next3'?3:1,months=[];
      for(var i=0;i<n;i++){var x=now.month-1+i;months.push({year:now.year+Math.floor(x/12),month:x%12+1});}
      var a=months[0],b=months[n-1];
      if(n===1){var one=MONTHS[a.month-1]+' '+a.year;return {months:months,label:one,within:'in '+MONTHS[a.month-1]};}
      var from=MONTHS[a.month-1]+(a.year===b.year?'':' '+a.year),to=MONTHS[b.month-1]+' '+b.year;
      return {months:months,label:from+' to '+to,within:'in the next '+n+' months'};
    },
    now:function(){var d=today();return {year:+d.slice(0,4),month:+d.slice(5,7)};},
    // Any Executive Board or committee chair role (not the site administration roles or the BOM Coordinator).
    isBoard:function(roles){return roles.some(function(k){return k!=='superuser'&&k!=='administrator'&&k!=='bom_chair'&&k!=='librarian'&&k!=='beginner_class_coordinator';});},
    // parity: 'even', 'odd' or null (any year)
    fits:function(parity,year){return !parity||(year%2===0)===(parity==='even');},
    applies:function(t,year){return year>=t.first_year&&(t.last_year==null||year<=t.last_year)&&T.fits(t.year_parity,year);},
    // -> {items, done:{'id|year':row}, checks:{'id|year':{role:row}}, holders:{role:[names]},
    //     own:[personal items], ownDone:{'id|year':row}, ownFailed}; rejects if the board list cannot be read
    load:function(){
      var sb=QGPC.sb;
      return Promise.all([
        sb.from('board_todos').select('*').order('month').order('created_at'),
        sb.from('board_todo_done').select('*'),
        sb.rpc('about_leaders'),
        sb.from('roles').select('role_key,label,sort_order,is_board').order('sort_order'),
        sb.from('board_todo_checks').select('*'),
        sb.from('personal_todos').select('*').order('month').order('created_at'),   // the database returns only your own
        sb.from('personal_todo_done').select('*')
      ]).then(function(r){
        if(r[0].error||r[1].error||r[3].error||r[4].error)throw (r[0].error||r[1].error||r[3].error||r[4].error);
        T.ROLES=(r[3].data||[]).filter(function(x){return x.sort_order>=10&&x.is_board;});
        var done={},checks={},holders={};
        (r[4].data||[]).forEach(function(c){var k=c.todo_id+'|'+c.year;(checks[k]=checks[k]||{})[c.role_key]=c;});
        (r[1].data||[]).forEach(function(d){done[d.todo_id+'|'+d.year]=d;});
        ((r[2]&&r[2].data)||[]).forEach(function(x){(holders[x.role_key]=holders[x.role_key]||[]).push(x.first_name+' '+x.last_name);});
        // If only the personal lists fail, the board list still shows.
        var ownFailed=!!(r[5].error||r[6].error),ownDone={};
        if(!ownFailed)(r[6].data||[]).forEach(function(d){ownDone[d.todo_id+'|'+d.year]=d;});
        return {items:r[0].data||[],done:done,checks:checks,holders:holders,
          own:ownFailed?[]:(r[5].data||[]),ownDone:ownDone,ownFailed:ownFailed};
      });
    },
    assigned:function(t,holders){
      var groups=T.GROUPS.filter(function(g){return t.roles.indexOf(g.key)>-1;});
      return groups.map(function(g){return g.label;}).concat(
        T.ROLES.filter(function(r){return t.roles.indexOf(r.role_key)>-1;}).map(function(r){
          var n=holders&&holders[r.role_key];return r.label+(n?' ('+n.join(', ')+')':'');
        })).join(', ');
    },
    // The roles that must each check a task off (groups spelled out).
    required:function(t){return T.ROLES.filter(function(r){return T.covers(t,[r.role_key]);});},
    shown:{},   // which "all roles" lists are open, kept across reloads
    // One task for one year, with a check box for each assigned role.
    // o = {data, year, roles (of the viewer), manage, changed() reload, fail(text), yours: show a "Yours" tag}
    // The database decides who may check, and marks the task complete once every role is checked.
    row:function(t,o){
      var key=t.id+'|'+o.year,d=o.data.done[key],ck=o.data.checks[key]||{},now=T.now();
      var need=T.required(t),mine=T.covers(t,o.roles);
      var future=o.year>now.year||(o.year===now.year&&t.month>now.month);
      var li=el('li','td'+(d?' done':''));
      var body=el('div','td-body');
      var head=el('span','td-title',t.title);
      if(o.yours&&mine)head.appendChild(el('span','chip blue','Yours'));
      if(!d&&(o.year<now.year||(o.year===now.year&&t.month<now.month)))head.appendChild(el('span','chip rust','Not done'));
      body.appendChild(head);
      if(t.details)body.appendChild(el('span','td-sub',t.details));
      var groups=T.GROUPS.filter(function(g){return t.roles.indexOf(g.key)>-1;});
      if(groups.length)body.appendChild(el('span','td-sub','Assigned to: '+groups.map(function(g){return g.label;}).join(', ')));
      li.appendChild(body);
      if(future&&!d){
        // The database refuses a check before the month starts, so show no check boxes yet.
        if(!groups.length)body.appendChild(el('span','td-sub','Assigned to: '+T.assigned(t,o.data.holders)));
        body.appendChild(el('span','td-prog','Can be checked off starting '+MONTHS[t.month-1]+' 1'+(o.year===now.year?'':', '+o.year)+'.'));
        return li;
      }

      function names(k){return (o.data.holders&&o.data.holders[k])||[];}
      function failed(r){
        var m=r&&r.error&&r.error.code==='P0001'&&r.error.message;
        o.fail(m||'That did not save. Please refresh the page and try again.');
      }
      function send(fn,args,onFail){
        QGPC.sb.rpc(fn,args).then(function(r){if(r.error){onFail();failed(r);return;}o.changed();});
      }
      // Removing a check or reopening throws away names and dates, so ask first.
      function ask(question,yes,go,back){
        var cf=el('div','confirm');
        cf.appendChild(el('p',null,question));
        var row=el('div','saverow');
        var y=el('button','btn-del solid',yes);y.type='button';
        var k=el('button','btn-cancel','Keep it');k.type='button';
        k.onclick=function(){li.removeChild(cf);back();};
        y.onclick=function(){y.disabled=true;go(function(){y.disabled=false;});};
        row.appendChild(y);row.appendChild(k);cf.appendChild(row);li.appendChild(cf);y.focus();
      }
      function roleLine(r){
        var c=ck[r.role_key],can=o.manage||o.roles.indexOf(r.role_key)>-1;
        var lab=el('label','td-main');
        var box=el('input');box.type='checkbox';box.checked=!!c;box.disabled=!can;
        if(!can)box.title='Only that role, the President or Vice President can mark this.';
        var txt=el('span','td-body');
        var n=names(r.role_key);
        txt.appendChild(el('span','td-role',r.label+(n.length?' ('+n.join(', ')+')':' (vacant)')));
        if(c)txt.appendChild(el('span','td-by','Checked by '+(c.checked_name||'a former member')+' on '+nice(c.checked_on)));
        lab.appendChild(box);lab.appendChild(txt);
        var args={p_todo:t.id,p_year:o.year,p_role:r.role_key};
        box.addEventListener('change',function(){
          if(box.checked){
            box.disabled=true;
            send('check_board_todo',args,function(){box.checked=false;box.disabled=false;});
          }else{
            box.checked=true;box.disabled=true;
            ask('Remove the check for '+r.label+'? The name and date will be removed'+(d?', and the task will show as not done.':'.'),'Yes, remove it',
              function(retry){send('uncheck_board_todo',args,retry);},
              function(){box.disabled=false;box.focus();});
          }
        });
        var item=el('li');item.appendChild(lab);return item;
      }
      function list(roles){var u=el('ul','td-roles');roles.forEach(function(r){u.appendChild(roleLine(r));});return u;}

      var rows;
      if(d){
        // A completed task stays complete, so only the roles that did check it are listed.
        rows=need.filter(function(r){return ck[r.role_key];});
        T.ROLES.forEach(function(r){if(ck[r.role_key]&&rows.indexOf(r)<0)rows.push(r);});
        li.appendChild(el('span','td-by',rows.length?'Complete':'Completed by '+(d.completed_name||'a former member')+' on '+nice(d.completed_on)));
      }else{
        rows=need;
        if(need.length>1){
          var waiting=need.filter(function(r){return !ck[r.role_key];});
          li.appendChild(el('span','td-prog',(need.length-waiting.length)+' of '+need.length+' roles checked.'
            +(waiting.length<=4?' Waiting on: '+waiting.map(function(r){return r.label;}).join(', ')+'.':'')));
        }
      }
      if(rows.length>4){
        // Long lists: your own roles stay in view, the rest sit behind a button.
        var own=rows.filter(function(r){return o.roles.indexOf(r.role_key)>-1;});
        var rest=rows.filter(function(r){return own.indexOf(r)<0;});
        if(own.length)li.appendChild(list(own));
        var more=el('details','td-more');
        more.appendChild(el('summary',null,own.length?'Show the other '+rest.length+' roles':'Show all '+rest.length+' roles'));
        more.appendChild(list(rest));more.open=!!T.shown[key];
        more.addEventListener('toggle',function(){T.shown[key]=more.open;});
        li.appendChild(more);
      }else if(rows.length)li.appendChild(list(rows));

      if(d&&!rows.length&&o.manage){
        var re=el('button','nbtn','Mark as not done');re.type='button';re.setAttribute('aria-label','Mark '+t.title+' as not done');
        re.onclick=function(){
          re.disabled=true;
          ask('Mark this as not done? The name and date will be removed.','Yes, not done',
            function(retry){send('reopen_board_todo',{p_todo:t.id,p_year:o.year},retry);},
            function(){re.disabled=false;re.focus();});
        };
        li.appendChild(re);
      }
      return li;
    },

    // ---------- personal items (only their owner sees them on the site) ----------
    // One time = starts and ends in the same year (an even/odd item stopped after one year still repeats by kind).
    isOnce:function(t){return !t.year_parity&&t.last_year===t.first_year;},
    often:function(t){
      if(T.isOnce(t))return 'One time: '+t.first_year;
      var how=t.year_parity==='even'?'Even years':t.year_parity==='odd'?'Odd years':'Every year';
      if(t.last_year==null)return how+', starting '+t.first_year;
      return how+' '+t.first_year+' to '+t.last_year;
    },
    // One personal item for one year. o = {data, year, changed() reload, fail(text)}
    ownRow:function(t,o){
      var d=o.data.ownDone[t.id+'|'+o.year],now=T.now();
      var future=o.year>now.year||(o.year===now.year&&t.month>now.month);
      var li=el('li','td'+(d?' done':''));
      var lab=el(future&&!d?'div':'label','td-main'),body=el('span','td-body');
      var head=el('span','td-title',t.title);
      head.appendChild(el('span','chip gray','Personal'));
      if(!d&&(o.year<now.year||(o.year===now.year&&t.month<now.month)))head.appendChild(el('span','chip rust','Not done'));
      body.appendChild(head);
      if(t.details)body.appendChild(el('span','td-sub',t.details));
      if(d)body.appendChild(el('span','td-by','Done on '+nice(d.done_on)));
      else if(future)body.appendChild(el('span','td-prog','Can be checked off starting '+MONTHS[t.month-1]+' 1'+(o.year===now.year?'':', '+o.year)+'.'));
      if(!future||d){
        var box=el('input');box.type='checkbox';box.checked=!!d;
        box.addEventListener('change',function(){
          var want=box.checked,q=QGPC.sb.from('personal_todo_done');
          box.disabled=true;
          (want?q.insert({todo_id:t.id,year:o.year}):q.delete().eq('todo_id',t.id).eq('year',o.year)).then(function(r){
            if(r.error){box.checked=!want;box.disabled=false;o.fail((r.error.code==='P0001'&&r.error.message)||'That did not save. Please refresh the page and try again.');return;}
            o.changed();
          });
        });
        lab.appendChild(box);
      }
      lab.appendChild(body);li.appendChild(lab);
      return li;
    },
    // Add or change a personal item. o = {item (when editing), saved(record), cancel()}. Returns the form.
    ownForm:function(o){
      var t=o.item,now=T.now(),n=++T.forms,touched=!!t;
      var f=el('form','ptform');f.noValidate=true;
      function field(parent,tag,id,label){
        var l=el('label',null,label);l.htmlFor=id+n;parent.appendChild(l);
        var x=el(tag,'field');x.id=id+n;parent.appendChild(x);return x;
      }
      function opt(sel,v,text){var x=el('option',null,text);x.value=v;sel.appendChild(x);}
      f.appendChild(el('h3',null,t?'Edit my item':'Add my own item'));
      f.appendChild(el('p','td-sub','Only you see your own items on the site.'));
      var title=field(f,'input','pt-title','Task (required)');title.maxLength=150;title.autocomplete='off';
      var det=field(f,'textarea','pt-det','Details (optional)');det.maxLength=600;det.rows=2;
      var row=el('div','ptrow');f.appendChild(row);
      function cell(){var c=el('div');row.appendChild(c);return c;}
      var month=field(cell(),'select','pt-month','Month');
      MONTHS.forEach(function(m,i){opt(month,i+1,m);});
      var rep=field(cell(),'select','pt-rep','How often');
      [['once','One time only'],['yearly','Every year'],['even','Even years'],['odd','Odd years']].forEach(function(x){opt(rep,x[0],x[1]);});
      var yc=cell(),year=field(yc,'select','pt-year','Year');
      function parity(){return rep.value==='even'||rep.value==='odd'?rep.value:null;}
      // The year list offers only years that suit the How often choice, newest first.
      function years(sel){
        var p=parity();year.textContent='';
        if(!T.fits(p,sel))sel++;
        var lo=Math.min(now.year-(p?2:1),sel),hi=Math.max(now.year+(p?5:3),sel);
        for(var y=hi;y>=lo;y--)if(T.fits(p,y))opt(year,y,String(y));
        year.value=sel;
        yc.firstChild.textContent=rep.value==='once'?'Year':'Starting year';
      }
      // A month already past this year most likely means the next one.
      function suggest(){return +month.value<now.month?now.year+1:now.year;}
      title.value=t?t.title:'';det.value=t&&t.details?t.details:'';
      month.value=t?t.month:now.month;
      rep.value=!t||T.isOnce(t)?'once':t.year_parity||'yearly';
      years(t?t.first_year:suggest());
      month.addEventListener('change',function(){if(!touched)years(suggest());});
      year.addEventListener('change',function(){touched=true;});
      rep.addEventListener('change',function(){years(touched?+year.value:suggest());});
      var err=el('p','msg err hidden');err.setAttribute('role','alert');f.appendChild(err);
      function bad(text){err.textContent=text;err.classList.remove('hidden');}
      var acts=el('div','saverow');
      var save=el('button','btn-save','Save item');save.type='submit';
      var cancel=el('button','btn-cancel','Cancel');cancel.type='button';cancel.onclick=function(){o.cancel();};
      acts.appendChild(save);acts.appendChild(cancel);f.appendChild(acts);
      f.addEventListener('submit',function(e){
        e.preventDefault();
        if(!title.value.trim()){bad('Please type the task.');title.focus();return;}
        var y=+year.value,last=null;
        if(rep.value==='once')last=y;
        // keep the end year of an item that was stopped earlier
        else if(t&&t.last_year!=null&&!T.isOnce(t)&&t.last_year>=y)last=t.last_year;
        var rec={title:title.value.trim(),details:det.value.trim()||null,month:+month.value,first_year:y,last_year:last,year_parity:parity()};
        save.disabled=true;err.classList.add('hidden');
        var tb=QGPC.sb.from('personal_todos');
        (t?tb.update(rec).eq('id',t.id):tb.insert(rec)).select().then(function(r){
          if(r.error||!r.data||!r.data.length){save.disabled=false;bad('That did not save. Please try again.');return;}
          o.saved(rec);
        });
      });
      f.focusFirst=function(){title.focus();};
      return f;
    },
    forms:0
  };
})();
