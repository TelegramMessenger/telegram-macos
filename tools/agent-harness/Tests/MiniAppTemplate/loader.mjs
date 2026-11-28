import { registerHooks } from 'node:module';

const targets = {
  sdk: new URL('./sdk/sdk.mjs', import.meta.url).href,
  'sdk/api': new URL('./sdk/sdk.mjs', import.meta.url).href,
  'sdk/db': new URL('./sdk/db.mjs', import.meta.url).href
};

registerHooks({
  resolve(specifier, context, nextResolve) {
    if (Object.hasOwn(targets, specifier)) return { url: targets[specifier], shortCircuit: true };
    return nextResolve(specifier, context);
  }
});
