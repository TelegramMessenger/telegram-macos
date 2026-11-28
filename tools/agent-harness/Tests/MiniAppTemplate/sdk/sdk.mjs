import { DatabaseSync } from 'node:sqlite';
import { createTables, makeDatabase } from './db.mjs';

export class EndpointError extends Error {
  constructor(description, parameters) {
    if (typeof description !== 'string') throw new TypeError('EndpointError description must be a string');
    if (parameters !== undefined && (typeof parameters !== 'object' || parameters === null || Array.isArray(parameters))) throw new TypeError('EndpointError parameters must be a plain object');
    super(description);
    this.parameters = parameters;
  }
}

export class BotApiError extends Error {
  constructor(method, code, description) {
    super(description);
    this.method = method;
    this.code = code;
    this.description = description;
  }
}

export const apiCalls = [];
export const apiResults = {};

export const api = new Proxy({}, {
  get(_, method) {
    return async (params = {}) => {
      apiCalls.push({ method, params });
      const result = apiResults[method];
      return typeof result === 'function' ? result(params) : result === undefined ? true : result;
    };
  }
});

let current = null;

export const db = new Proxy({}, {
  get(_, name) {
    if (!current) throw new Error('openDatabase first');
    return current[name];
  }
});

export function openDatabase(schema) {
  const database = new DatabaseSync(':memory:');
  createTables(database, schema);
  current = makeDatabase(database);
  return database;
}

export function resetApi() {
  apiCalls.length = 0;
  for (const key of Object.keys(apiResults)) delete apiResults[key];
}
