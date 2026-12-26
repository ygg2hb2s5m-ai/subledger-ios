// Loaded only by the simulator probe. No production data or network access.
(async function checkNavigation() {
  const delay = ms => new Promise(resolve => setTimeout(resolve, ms));
  const find = selector => document.querySelector(selector);
  const send = (action, values = {}) => window.webkit.messageHandlers.orbidue.postMessage({action,...values});
  const step = sessionStorage.getItem('qa-step') || 'start';
  const label = 'Orbidue CI 53';
  const viewport = () => window.orbidueHost.readiness();
  let point = 'launch';
  async function until(name, test, attempts = 100) {
    point = name;
    for (let n=0;n<attempts;n++) {
      if (test()) return;
      await delay(250);
    }
    throw Error(name);
  }
  function next(value) {
    sessionStorage.setItem('qa-step', value);
    find('#model62').click();
  }
  async function shot(name, pose=name) {
    await until(name,()=>viewport().pose===pose && viewport().ready);
    await delay(1400);
    const {tabs,covers}=viewport();
    if(tabs!==5 || covers!==72)throw Error('assets');
    window.reviewSaved='';
    send('reviewPhoto',{name,pose,tabs,covers});
    await until('snapshot-'+name,()=>window.reviewSaved===name,200);
  }
  async function change(shape) {
    point = 'change-'+shape;
    find('[data-shape='+shape+']').click();
    await until(point,()=>viewport().pose===shape);
    await delay(1000);
  }
  const includesEntry = () => find('#dc-phone').innerText.includes(label);
  try {
    await delay(4800);
    if(step === 'start') {
      await shot('regular');
      await change('compact'); await shot('compact');
      await change('table'); await shot('table');
      await change('regular');
      next('standard');
    } else if(step === 'standard') {
      await shot('standard');
      find('#dc-tabs [data-tab=deck]').click();
      await delay(600);
      point = 'add';
      find('[data-do=add]').click();
      await until('editor',()=>find('form[data-form^="editor:"]'));
      const form = find('form[data-form^="editor:"]');
      await delay(600);
      for (const [key,val] of [['name',label],['amount','123.45']]) {
        const field = form.elements.namedItem(key);
        field.value=val;
        for (const type of ['input','change'])field.dispatchEvent(new Event(type,{bubbles:true}));
      }
      await delay(400);
      find('[data-do=save]').click();
      await until('save',includesEntry);
      await delay(1300);
      next('duo');
    } else if(step === 'duo') {
      await until('duo-record',()=>viewport().pose==='regular' && includesEntry());
      for(const pose of ['compact','table','regular']) await change(pose);
      next('return');
    } else if(step === 'return') {
      await until('shared-record',()=>viewport().pose==='standard' && includesEntry());
      send('reviewState',{state:'records-pass'});
      next('wide');
    } else if(step === 'wide') {
      await until('wide-start',()=>viewport().pose==='regular');
      send('reviewRotate');
      await until('landscape',()=>innerWidth>innerHeight);
      await shot('landscape','regular');
      send('reviewState',{state:'pass'});
    } else throw Error('step');
  } catch {
    send('reviewState',{state:'fail-'+step+'-'+point});
  }
})();
