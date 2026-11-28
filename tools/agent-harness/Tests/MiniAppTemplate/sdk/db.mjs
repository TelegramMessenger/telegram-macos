const tableMeta = Symbol('table');

function column(type, name, options = {}) {
  const definition = { type, name, options, primaryKey: false, autoIncrement: false, notNull: false, unique: false, defaultValue: undefined };
  const builder = {
    definition,
    primaryKey(settings = {}) {
      definition.primaryKey = true;
      definition.autoIncrement = Boolean(settings.autoIncrement);
      return builder;
    },
    notNull() {
      definition.notNull = true;
      return builder;
    },
    unique() {
      definition.unique = true;
      return builder;
    },
    default(value) {
      definition.defaultValue = value;
      return builder;
    }
  };
  return builder;
}

export const integer = (name, options) => column('INTEGER', name, options);
export const text = (name, options) => column('TEXT', name, options);
export const real = (name, options) => column('REAL', name, options);
export const boolean = (name, options) => column('BOOLEAN', name, options);

export function table(name, columns) {
  const result = { [tableMeta]: { name, columns: {} } };
  for (const [key, builder] of Object.entries(columns)) {
    const definition = { ...builder.definition, name: builder.definition.name || key, key };
    result[tableMeta].columns[key] = definition;
    result[key] = { table: name, column: definition.name, key };
  }
  return result;
}

export const eq = (left, right) => ({ sql: `"${left.column}" = ?`, values: [right] });
export const desc = (ref) => `"${ref.column}" DESC`;
export const asc = (ref) => `"${ref.column}" ASC`;

export function createTables(database, schema) {
  for (const value of Object.values(schema)) {
    const meta = value && value[tableMeta];
    if (!meta) continue;
    const parts = Object.values(meta.columns).map((definition) => {
      let line = `"${definition.name}" ${definition.type === 'BOOLEAN' ? 'INTEGER' : definition.type}`;
      if (definition.primaryKey) line += ' PRIMARY KEY' + (definition.autoIncrement ? ' AUTOINCREMENT' : '');
      if (definition.notNull) line += ' NOT NULL';
      if (definition.unique) line += ' UNIQUE';
      if (definition.defaultValue !== undefined) line += ` DEFAULT ${typeof definition.defaultValue === 'string' ? `'${definition.defaultValue.replace(/'/g, "''")}'` : Number(definition.defaultValue)}`;
      return line;
    });
    database.exec(`CREATE TABLE IF NOT EXISTS "${meta.name}" (${parts.join(', ')})`);
  }
}

function toRow(meta, raw) {
  if (!raw) return null;
  const row = {};
  for (const definition of Object.values(meta.columns)) {
    const value = raw[definition.name];
    row[definition.key] = definition.type === 'BOOLEAN' && value !== null ? Boolean(value) : value;
  }
  return row;
}

function toColumns(meta, values) {
  const entries = Object.entries(values).filter(([, value]) => value !== undefined);
  for (const [key] of entries) {
    if (!meta.columns[key]) throw new Error(`unknown column ${key} in ${meta.name}`);
  }
  return entries.map(([key, value]) => [meta.columns[key].name, typeof value === 'boolean' ? Number(value) : value]);
}

export function makeDatabase(database) {
  const run = (sql, values) => database.prepare(sql).run(...values);
  const all = (sql, values) => database.prepare(sql).all(...values);
  return {
    async $count(target) {
      return Number(all(`SELECT COUNT(*) AS count FROM "${target[tableMeta].name}"`, [])[0].count);
    },
    select() {
      const query = { where: null, order: [], limit: null, offset: null, meta: null };
      const chain = {
        from(target) {
          query.meta = target[tableMeta];
          return chain;
        },
        where(condition) {
          query.where = condition;
          return chain;
        },
        orderBy(...order) {
          query.order = order;
          return chain;
        },
        limit(count) {
          query.limit = count;
          return chain;
        },
        offset(count) {
          query.offset = count;
          return chain;
        },
        async all() {
          let sql = `SELECT * FROM "${query.meta.name}"`;
          const values = [];
          if (query.where) {
            sql += ` WHERE ${query.where.sql}`;
            values.push(...query.where.values);
          }
          if (query.order.length) sql += ` ORDER BY ${query.order.join(', ')}`;
          if (query.limit !== null) sql += ` LIMIT ${Number(query.limit)}`;
          if (query.offset !== null) sql += ` OFFSET ${Number(query.offset)}`;
          return all(sql, values).map((raw) => toRow(query.meta, raw));
        },
        async get() {
          return (await chain.limit(1).all())[0] || null;
        }
      };
      return chain;
    },
    insert(target) {
      const meta = target[tableMeta];
      const state = { values: null, returning: false, conflict: null };
      const chain = {
        values(values) {
          state.values = values;
          return chain;
        },
        returning() {
          state.returning = true;
          return chain;
        },
        onConflictDoUpdate({ target: ref, set }) {
          state.conflict = { column: ref.column, set };
          return chain;
        },
        async run() {
          const columns = toColumns(meta, state.values);
          let sql = `INSERT INTO "${meta.name}" (${columns.map(([name]) => `"${name}"`).join(', ')}) VALUES (${columns.map(() => '?').join(', ')})`;
          const values = columns.map(([, value]) => value);
          if (state.conflict) {
            const updates = toColumns(meta, state.conflict.set);
            sql += ` ON CONFLICT("${state.conflict.column}") DO UPDATE SET ${updates.map(([name]) => `"${name}" = ?`).join(', ')}`;
            values.push(...updates.map(([, value]) => value));
          }
          if (state.returning) return all(sql + ' RETURNING *', values).map((raw) => toRow(meta, raw));
          const result = run(sql, values);
          return { rowsAffected: Number(result.changes), lastInsertRowid: Number(result.lastInsertRowid), rows: [] };
        }
      };
      return chain;
    },
    update(target) {
      const meta = target[tableMeta];
      const state = { set: null, where: null };
      const chain = {
        set(values) {
          state.set = values;
          return chain;
        },
        where(condition) {
          state.where = condition;
          return chain;
        },
        async run() {
          const columns = toColumns(meta, state.set);
          const result = run(`UPDATE "${meta.name}" SET ${columns.map(([name]) => `"${name}" = ?`).join(', ')} WHERE ${state.where.sql}`, [...columns.map(([, value]) => value), ...state.where.values]);
          return { rowsAffected: Number(result.changes), lastInsertRowid: 0, rows: [] };
        }
      };
      return chain;
    },
    delete(target) {
      const meta = target[tableMeta];
      const state = { where: null };
      const chain = {
        where(condition) {
          state.where = condition;
          return chain;
        },
        async run() {
          const result = run(`DELETE FROM "${meta.name}" WHERE ${state.where.sql}`, state.where.values);
          return { rowsAffected: Number(result.changes), lastInsertRowid: 0, rows: [] };
        }
      };
      return chain;
    }
  };
}
