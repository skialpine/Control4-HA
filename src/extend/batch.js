// How long a list takes, in words.
function batchTime(seconds) {
  "use strict";
  const minutes = Math.ceil(seconds / 60);
  return minutes < 2 ? "about a minute" : "about " + minutes + " minutes";
}
// Shown beside the button that starts a list, so nobody takes a busy Composer for a hung one.
// eslint-disable-next-line no-unused-vars
function batchNotice(count, seconds) {
  "use strict";
  if (!count) return "";
  return "This takes " + batchTime(seconds) + " for " + count + (count === 1 ? " device" : " devices") +
    ". Composer opens each new device as it is added, which closes this page, and may stop responding for short periods. Setup goes on in the driver. When Composer stops moving, select this driver again to see the result.";
}
// Shows a list that extend.batch runs in the driver. The page may be closed and opened again while it runs.
//   read      returns a promise for the driver's state
//   describe  returns the text for a running state
//   finished  gets the state of a list that ended, or nothing if the driver has none
//   lost      gets the error when the driver no longer answers
// Pass each state that the driver pushes to `receive`. The page also asks, in case one is lost.
// eslint-disable-next-line no-unused-vars
function createBatchView(options) {
  "use strict";
  const {read, describe, finished, lost, wait = 5000, tries = 4} = options;
  const el = id => document.getElementById(id);
  let timer, watching = 0, receive = () => {};
  function stop() {
    receive = () => {};
    watching++;
    clearTimeout(timer);
  }
  function show(state) {
    const text = describe(state) + (state.left ? " " + batchTime(state.left).replace(/^a/, "A") + " left." : "");
    // Announce changes only.
    if (el("setup-progress-status").textContent !== text) el("setup-progress-status").textContent = text;
    el("setup-progress-bar").max = state.total * state.steps;
    el("setup-progress-bar").value = (state.step - 1) * state.total + state.index - 1;
  }
  function watch(state) {
    stop();
    const own = watching;
    let failures = 0;
    if (state) show(state);
    receive = next => {
      failures = 0;
      clearTimeout(timer);
      if (next && next.running) {
        show(next);
        timer = setTimeout(check, wait);
      } else {
        stop();
        finished(next);
      }
    };
    async function check() {
      // A state pushed while this asks is newer than the answer, and has set its own timer.
      const asked = timer;
      let next;
      try {
        next = await read();
      } catch (error) {
        if (own !== watching || timer !== asked) return;
        if (++failures < tries) {
          timer = setTimeout(check, wait);
        } else {
          stop();
          lost(error);
        }
        return;
      }
      if (own === watching && timer === asked) receive(next);
    }
    timer = setTimeout(check, state ? wait : 0);
  }
  return {watch, stop, receive: state => receive(state)};
}
