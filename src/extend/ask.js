// Asks a driver for something and waits for the answer to that request. While a controller is busy, an
// answer can take a minute, so a read goes out again under the same request ID and any answer to it counts.
// A request that changes something goes out once.
//   busy   called when an answer takes longer than `notice` ms
// The returned function takes the link (Kit or Kit.follow), command, parameters and answer name. Its
// options are read, for a request that changes nothing, quiet, to leave out `busy`, and wait.
// eslint-disable-next-line no-unused-vars
function createAsk(options) {
  "use strict";
  const {busy = () => {}, notice = 8000, wait = 35000, tries = 4, pause = 3000} = options || {};
  const sleep = ms => new Promise(resolve => setTimeout(resolve, ms));
  // Requests by ID. A link's call ends with the next push of the same name, even a late answer to another request.
  const pending = new Map(), heard = new WeakMap();
  function hear(link, answer) {
    if (!heard.has(link)) heard.set(link, new Set());
    if (heard.get(link).has(answer)) return;
    heard.get(link).add(answer);
    const take = reply => {
      if (reply && pending.has(reply.request)) pending.get(reply.request)(reply);
    };
    if (link.listen) link.listen(answer, take);
    else link.on((name, reply) => name === answer && take(reply));
  }
  return async function ask(link, command, params, answer, {read, quiet, wait:limit = wait} = {}) {
    const request = String(Date.now()) + Math.random();
    const answered = new Promise(resolve => pending.set(request, resolve));
    hear(link, answer);
    const slow = setTimeout(quiet ? () => {} : busy, notice);
    try {
      for (let left = read ? tries : 1; left > 0; left--) {
        const end = Date.now() + limit;
        let reply = await Promise.race([answered, link.call(command, {...params, request}, answer, limit)]);
        // An answer to an earlier request. This one's can still come.
        if (reply && reply.request && reply.request !== request) {
          reply = await Promise.race([answered, sleep(end - Date.now())]);
        }
        if (reply && reply.request === request) {
          if (reply.error) throw Error(reply.error);
          return reply;
        }
        // The controller refused it.
        if (reply && left > 1) await sleep(pause);
      }
    } finally {
      pending.delete(request);
      clearTimeout(slow);
    }
    throw Error("No reply. Check the connection and refresh before trying again.");
  };
}
