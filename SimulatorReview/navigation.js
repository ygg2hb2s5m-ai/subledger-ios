(async function checkNavigation() {
  const delay = ms => new Promise(resolve => setTimeout(resolve, ms));
  const find = selector => document.querySelector(selector);
  const assert = condition => { if (!condition) throw new Error('Unexpected layout'); };
  const report = state => window.webkit.messageHandlers.orbidue.postMessage({action:'layoutProbe',state});
  const step = sessionStorage.getItem('qa-step') || 'first';
  const label = 'Orbidue CI 53';
  try {
    await delay(4400);
    const pose = () => find('#dc-phone').dataset.pose;
    const view = () => find('#dc-phone').innerText;
    const next = value => {
      sessionStorage.setItem('qa-step',value);
      find('#model62').click();
    };
    if(step === 'first') {
      assert(pose() === 'standard');
      find('#dc-tabs [data-tab=deck]').click();
      await delay(400);
      find('[data-do=add]').click();
      await delay(500);
      const form = find('form[data-form^="editor:"]');
      for (const [key,val] of [['name',label],['amount','123.45']]) {
        const input = form.elements.namedItem(key);
        input.value = val;
        input.dispatchEvent(new Event('input',{bubbles:true}));
        input.dispatchEvent(new Event('change',{bubbles:true}));
      }
      await delay(250);
      find('[data-do=save]').click();
      await delay(900);
      assert(view().includes(label));
      next('duo');
    } else if(step === 'duo') {
      assert(pose()==='regular' && view().includes(label));
      for (const target of ['compact','table','regular']) {
        find('[data-shape='+target+']').click();
        await delay(750);
        assert(pose()===target);
      }
      next('back');
    } else {
      assert(step==='back' && pose()==='standard' && view().includes(label));
      report('pass');
    }
  } catch { report('fail'); }
})();
