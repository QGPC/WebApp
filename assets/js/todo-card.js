// The Board To-Do List card, as shown on the member home page and the Board page.
// The page supplies the card's markup (#todo-card and the ids inside it). The viewer's choices
// (view, months shown, minimized) are remembered in this browser and apply to both pages.
// Requires auth.js and board-todos.js first.
window.QGPCTodoCard=function(m,roles,isAdm,has){
  var $=function(i){return document.getElementById(i)};
  var tdAll=isAdm||has('president')||has('vice_president');   // who may see all, and mark any
  // The viewer's three choices are remembered in this browser only.
  var tdGet=function(k){try{return localStorage.getItem('qgpc_todo_'+k+'_'+m.id);}catch(e){return null;}};
  var tdPut=function(k,v){try{localStorage.setItem('qgpc_todo_'+k+'_'+m.id,v);}catch(e){}};
  var tdView=tdGet('view'),tdPeriod=tdGet('period');
  if(tdPeriod!=='next3'&&tdPeriod!=='next12')tdPeriod='month';
  var tdFail=function(t){var n=$('todo-err');n.textContent=t;n.classList.remove('hidden');$('todo-card').classList.remove('hidden');};
  var tdFold=function(min){
    $('todo-body').classList.toggle('hidden',min);$('todo-card').classList.toggle('min',min);
    var b=$('todo-min');b.textContent=min?'Show':'Minimize';b.setAttribute('aria-expanded',min?'false':'true');
  };
  var tdLoad=function(){
    var T=QGPCTodos,now=T.now();
    return T.load().then(function(d){
      var p=T.period(tdPeriod,now),ul=$('todo-list');
      $('todo-h').textContent='Board To-Do List: '+p.label;
      ul.textContent='';$('todo-err').classList.add('hidden');
      // The tasks and your own items in each of these months, in order. They can come round in the next year.
      var inMonths=function(months){
        var out=[];
        months.forEach(function(w){
          [[d.items,false],[d.own,true]].forEach(function(src){src[0].forEach(function(t){
            if(t.month===w.month&&T.applies(t,w.year))out.push({t:t,own:src[1],year:w.year,month:w.month});
          });});
        });
        return out;
      };
      var all=inMonths(p.months),mine=all.filter(function(x){return x.own||T.covers(x.t,roles);});
      // "Only mine" is the starting view only when a board task is assigned to you.
      var view=!tdAll?'mine':(tdView||(mine.some(function(x){return !x.own;})?'mine':'all'));
      var list=view==='all'?all:mine,shownMonth=0;
      list.forEach(function(x){
        if(p.months.length>1&&x.month!==shownMonth){
          shownMonth=x.month;
          var head=T.el('li','td-month');head.appendChild(T.el('h3',null,T.MONTHS[x.month-1]+' '+x.year));ul.appendChild(head);
        }
        ul.appendChild(x.own?T.ownRow(x.t,{data:d,year:x.year,changed:tdLoad,fail:tdFail}):
          T.row(x.t,{data:d,year:x.year,roles:roles,yours:view==='all',manage:tdAll,changed:tdLoad,fail:tdFail}));
      });
      if(d.ownFailed)tdFail('We couldn\u2019t load your own items. Please refresh the page.');
      $('todo-add').disabled=d.ownFailed;
      $('todo-view').classList.toggle('hidden',!tdAll);
      [].forEach.call($('todo-view').children,function(b){
        var on=b.getAttribute('data-v')===view;
        b.classList.toggle('solid',on);b.setAttribute('aria-pressed',on?'true':'false');
      });
      $('todo-none').textContent=(view==='all'?'There are no items ':'Nothing is assigned to you ')+p.within+'.';
      $('todo-none').classList.toggle('hidden',list.length>0);
      $('todo-card').classList.remove('hidden');
    },function(){tdFail('We couldn\u2019t load this. Please try again.');});
  };
  $('todo-min').addEventListener('click',function(){
    var min=!$('todo-card').classList.contains('min');tdFold(min);tdPut('min',min?'1':'0');
  });
  [].forEach.call($('todo-view').children,function(b){
    b.addEventListener('click',function(){tdView=b.getAttribute('data-v');tdPut('view',tdView);tdLoad();});
  });
  var tdNote=function(t){var n=$('todo-note');n.textContent=t;n.classList.toggle('hidden',!t);};
  var tdCloseForm=function(){$('todo-form').textContent='';$('todo-add').classList.remove('hidden');};
  $('todo-add').addEventListener('click',function(){
    tdNote('');
    var form=QGPCTodos.ownForm({
      cancel:function(){tdCloseForm();$('todo-add').focus();},
      saved:function(rec){
        var T=QGPCTodos;
        var shown=T.period(tdPeriod,T.now()).months.some(function(w){return w.month===rec.month&&T.applies(rec,w.year);});
        tdCloseForm();
        tdLoad().then(function(){
          tdNote(shown?'Added.':'Added. It is for '+T.MONTHS[rec.month-1]+', outside what is showing; see it on My To-Do List.');
          $('todo-add').focus();
        });
      }
    });
    $('todo-form').appendChild(form);$('todo-add').classList.add('hidden');form.focusFirst();
  });
  $('todo-period').value=tdPeriod;
  $('todo-period').addEventListener('change',function(){tdNote('');tdPeriod=this.value;tdPut('period',tdPeriod);tdLoad();});
  tdFold(tdGet('min')==='1');
  tdLoad();
};
