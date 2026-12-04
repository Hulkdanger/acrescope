module.exports = {
  root: true,
  env: { node: true, es2022: true },
  parser: "@typescript-eslint/parser",
  parserOptions: {
    project: ["./tsconfig.json"]
  },
  plugins: ["@typescript-eslint"],
  ignorePatterns: [
    "**/*.js",          // don't try to parse compiled JS
    "../swarmify_ttl/**" // ignore the accidental repo
  ],
  rules: {
    "object-curly-spacing": ["error", "never"]
  }
};

