// Exercise the subset of schema keywords used by these fixtures.
export function fixtureMatcher($defs) {
  return function accepts(rule, value) {
    const base = rule.$ref?.split('/').slice(2).reduce((obj, key) => obj[key], $defs);
    if (base && !accepts(base, value)) return false;
    if (rule.type === 'array') {
      if (!Array.isArray(value)) return false;
      if (rule.items && !value.every(item => accepts(rule.items, item))) return false;
      if (rule.uniqueItems && new Set(value).size !== value.length) return false;
    } else if (rule.type === 'integer' ? !Number.isInteger(value) : rule.type && typeof value !== rule.type) return false;
    if (rule.contains && !value.some(item => accepts(rule.contains, item))) return false;
    if (rule.allOf && !rule.allOf.every(branch => accepts(branch, value))) return false;
    if (rule.enum && !rule.enum.includes(value)) return false;
    if ('const' in rule && value !== rule.const) return false;
    if (rule.oneOf && rule.oneOf.filter(branch => accepts(branch, value)).length !== 1) return false;
    if (rule.if && accepts(rule.if, value) && !accepts(rule.then, value)) return false;
    if (rule.not && accepts(rule.not, value)) return false;
    if (rule.type === 'object' && (!value || Array.isArray(value))) return false;
    if (rule.required?.some(key => !Object.hasOwn(value, key))) return false;
    if (rule.minProperties && Object.keys(value).length < rule.minProperties) return false;
    if (rule.unevaluatedProperties === false) {
      const allowed = { ...base.properties, ...rule.properties };
      if (Object.keys(value).some(key => !Object.hasOwn(allowed, key))) return false;
    }
    if (rule.properties) {
      for (const [key, item] of Object.entries(value)) {
        if (Object.hasOwn(rule.properties, key)) {
          if (!accepts(rule.properties[key], item)) return false;
        } else if (rule.additionalProperties === false) return false;
      }
    }
    if (rule.maxLength && [...value].length > rule.maxLength) return false;
    return !rule.pattern || new RegExp(rule.pattern, 'u').test(value);
  };
}
