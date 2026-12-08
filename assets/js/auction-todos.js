// Auction Committee To-Do List: shared by the member home card and auction-todos.html (see supabase/100).
// Requires auth.js and board-todos.js first.
(function(){
  var T=window.QGPCTodos,el=T.el;
  var A=window.QGPCAuctionTodos={
    POSITIONS:[['chair','Auction Chair'],['publicity','Publicity'],['coordinator','Volunteer Coordinator'],
      ['atlarge1','At Large 1'],['atlarge2','At Large 2'],['atlarge3','At Large 3']],
    load:function(year){
      return QGPC.sb.rpc('auction_todo_data',year?{p_year:year}:{}).then(function(r){
        if(r.error||!r.data)throw (r.error||new Error('no data'));
        var d=r.data,checks={};
        d.checks.forEach(function(c){(checks[c.todo_id]=checks[c.todo_id]||{})[c.position]=c;});
        d.checks=checks;return d;
      });
    },
    // The calendar year a task falls in for the auction being shown.
    yearOf:function(t,data){return data.year-t.years_before;},
    done:function(t,data){var c=data.checks[t.id]||{};return t.positions.every(function(p){return c[p];});},
    isMine:function(t,data){return t.positions.some(function(p){return data.mine.indexOf(p)>-1;});},
    // One task with a check box for each assigned position. o = {data, changed() reload, fail(text), yours}
    row:function(t,o){
      var data=o.data,ck=data.checks[t.id]||{},now=T.now(),y=A.yearOf(t,data),done=A.done(t,data);
      var future=y>now.year||(y===now.year&&t.month>now.month);
      var past=y<now.year||(y===now.year&&t.month<now.month);
      var li=el('li','td'+(done?' done':'')),body=el('div','td-body');
      var head=el('span','td-title',t.title);
      if(o.yours&&A.isMine(t,data))head.appendChild(el('span','chip blue','Yours'));
      if(!done&&past)head.appendChild(el('span','chip rust','Not done'));
      body.appendChild(head);
      if(t.details)body.appendChild(el('span','td-sub',t.details));
      li.appendChild(body);
      function who(p){var n=data.holders[p];return n?' ('+n.join(', ')+')':' (vacant)';}
      var need=A.POSITIONS.filter(function(p){return t.positions.indexOf(p[0])>-1;});
      if(future){
        body.appendChild(el('span','td-sub','Assigned to: '+need.map(function(p){return p[1]+who(p[0]);}).join(', ')));
        body.appendChild(el('span','td-prog','Can be checked off starting '+T.MONTHS[t.month-1]+' 1'+(y===now.year?'':', '+y)+'.'));
        return li;
      }
      if(done)li.appendChild(el('span','td-by','Complete'));
      var ul=el('ul','td-roles');
      need.forEach(function(p){
        var c=ck[p[0]],can=data.manage||data.mine.indexOf(p[0])>-1;
        var lab=el('label','td-main'),box=el('input'),txt=el('span','td-body');
        box.type='checkbox';box.checked=!!c;box.disabled=!can;
        if(!can)box.title='Only that position or the Auction Chair can mark this.';
        txt.appendChild(el('span','td-role',p[1]+who(p[0])));
        if(c)txt.appendChild(el('span','td-by','Checked by '+(c.checked_name||'a former member')+' on '+T.nice(c.checked_on)));
        lab.appendChild(box);lab.appendChild(txt);
        function send(on,back){
          box.disabled=true;
          QGPC.sb.rpc('auction_todo_check',{p_todo:t.id,p_year:data.year,p_position:p[0],p_on:on}).then(function(r){
            if(r.error){back();o.fail((r.error.code==='P0001'&&r.error.message)||'That did not save. Please refresh the page and try again.');return;}
            o.changed();
          });
        }
        box.addEventListener('change',function(){
          if(box.checked){send(true,function(){box.checked=false;box.disabled=false;});return;}
          box.checked=true;box.disabled=true;
          var cf=el('div','confirm'),row=el('div','saverow');
          cf.appendChild(el('p',null,'Remove the check for '+p[1]+'? The name and date will be removed.'));
          var yes=el('button','btn-del solid','Yes, remove it');yes.type='button';
          var keep=el('button','btn-cancel','Keep it');keep.type='button';
          keep.onclick=function(){li.removeChild(cf);box.disabled=false;box.focus();};
          yes.onclick=function(){yes.disabled=true;send(false,function(){yes.disabled=false;});};
          row.appendChild(yes);row.appendChild(keep);cf.appendChild(row);li.appendChild(cf);yes.focus();
        });
        var item=el('li');item.appendChild(lab);ul.appendChild(item);
      });
      li.appendChild(ul);
      return li;
    },
    // The home page card. Shown only to the Auction Chair and this auction's committee members.
    // withOwn: also show and add personal items (for people who have no Board To-Do card).
    card:function(m,withOwn){
      var $=function(i){return document.getElementById(i)};
      var get=function(k){try{return localStorage.getItem('qgpc_actodo_'+k+'_'+m.id);}catch(e){return null;}};
      var put=function(k,v){try{localStorage.setItem('qgpc_actodo_'+k+'_'+m.id,v);}catch(e){}};
      var view=get('view'),period=get('period');
      if(period!=='next3'&&period!=='next12')period='month';
      function fail(t){var n=$('actodo-err');n.textContent=t;n.classList.remove('hidden');}
      function fold(min){
        $('actodo-body').classList.toggle('hidden',min);$('actodo-card').classList.toggle('min',min);
        var b=$('actodo-min');b.textContent=min?'Show':'Minimize';b.setAttribute('aria-expanded',min?'false':'true');
      }
      function note(t){var n=$('actodo-note');n.textContent=t;n.classList.toggle('hidden',!t);}
      function closeForm(){$('actodo-form').textContent='';$('actodo-add').classList.remove('hidden');}
      function load(){
        return A.load().then(function(d){
          if(!d.mine.length)return;
          return (withOwn?T.load().catch(function(){return {own:[],ownDone:{},ownFailed:true};}):Promise.resolve(null)).then(function(mineData){
          var chair=d.mine.indexOf('chair')>-1,p=T.period(period,T.now()),ul=$('actodo-list');
          $('actodo-h').textContent='Auction Committee To-Do List: '+p.label;
          ul.textContent='';$('actodo-err').classList.add('hidden');
          var all=[];
          p.months.forEach(function(w){d.items.forEach(function(t){if(t.month===w.month&&A.yearOf(t,d)===w.year)all.push(t);});});
          var mine=all.filter(function(t){return A.isMine(t,d);});
          var v=!chair?'mine':(view||(mine.length?'mine':'all'));
          var list=v==='all'?all:mine,count=0;
          p.months.forEach(function(w){
            var rows=list.filter(function(t){return t.month===w.month&&A.yearOf(t,d)===w.year;})
              .map(function(t){return A.row(t,{data:d,yours:v==='all',changed:load,fail:fail});});
            if(mineData)mineData.own.forEach(function(t){
              if(t.month===w.month&&T.applies(t,w.year))rows.push(T.ownRow(t,{data:mineData,year:w.year,changed:load,fail:fail}));
            });
            if(!rows.length)return;
            if(p.months.length>1){var h=el('li','td-month');h.appendChild(el('h3',null,T.MONTHS[w.month-1]+' '+w.year));ul.appendChild(h);}
            rows.forEach(function(r){ul.appendChild(r);});count+=rows.length;
          });
          if(mineData&&mineData.ownFailed)fail('We couldn\u2019t load your own items. Please refresh the page.');
          $('actodo-own').classList.toggle('hidden',!mineData);
          if(mineData)$('actodo-add').disabled=mineData.ownFailed;
          $('actodo-view').classList.toggle('hidden',!chair);
          [].forEach.call($('actodo-view').children,function(b){
            var on=b.getAttribute('data-v')===v;b.classList.toggle('solid',on);b.setAttribute('aria-pressed',on?'true':'false');
          });
          $('actodo-manage').classList.toggle('hidden',!chair);
          $('actodo-sheet').classList.toggle('hidden',d.mine.indexOf('coordinator')<0);
          $('actodo-none').textContent=(v==='all'?'There are no items ':'Nothing is assigned to you ')+p.within+'.';
          $('actodo-none').classList.toggle('hidden',count>0);
          $('actodo-card').classList.remove('hidden');
          });
        },function(){if(!$('actodo-card').classList.contains('hidden'))fail('We couldn’t load this. Please try again.');});
      }
      $('actodo-min').addEventListener('click',function(){var min=!$('actodo-card').classList.contains('min');fold(min);put('min',min?'1':'0');});
      [].forEach.call($('actodo-view').children,function(b){b.addEventListener('click',function(){view=b.getAttribute('data-v');put('view',view);load();});});
      $('actodo-add').addEventListener('click',function(){
        note('');
        var form=T.ownForm({
          cancel:function(){closeForm();$('actodo-add').focus();},
          saved:function(rec){
            var shown=T.period(period,T.now()).months.some(function(w){return w.month===rec.month&&T.applies(rec,w.year);});
            closeForm();
            load().then(function(){
              note(shown?'Added.':'Added. It is for '+T.MONTHS[rec.month-1]+', outside what is showing; see it on My To-Do List.');
              $('actodo-add').focus();
            });
          }
        });
        $('actodo-form').appendChild(form);$('actodo-add').classList.add('hidden');form.focusFirst();
      });
      $('actodo-period').value=period;
      $('actodo-period').addEventListener('change',function(){period=this.value;put('period',period);note('');load();});
      fold(get('min')==='1');
      load();
    }
  };
})();
