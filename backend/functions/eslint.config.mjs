// functions/eslint.config.mjs
import tseslint from "typescript-eslint";

/**
 * Lint ONLY TS in functions/src.
 * Use the NON-typechecked preset to avoid "no-unsafe-*" rules.
 * Also explicitly turn off any stragglers.
 */
export default [
  { ignores: ["lib/**", "dist/**", "src/**/*.js", "../swarmify_ttl/**"] },

  // Non type-checked recommended config (no "no-unsafe-*" rules)
  ...tseslint.configs.recommended,

  {
    files: ["src/**/*.ts"],
    rules: {
      "object-curly-spacing": ["error", "never"],

      // make sure these cannot fire
      "@typescript-eslint/no-unsafe-assignment": "off",
      "@typescript-eslint/no-unsafe-member-access": "off",
      "@typescript-eslint/no-unsafe-argument": "off",
      "@typescript-eslint/no-unsafe-return": "off",
      "@typescript-eslint/no-unnecessary-type-assertion": "off",
      "@typescript-eslint/no-explicit-any": "off",

      // don’t fail deploy on unused vars (prefix _ to silence)
      "@typescript-eslint/no-unused-vars": ["warn", { argsIgnorePattern: "^_", varsIgnorePattern: "^_" }]
    }
  }
];

