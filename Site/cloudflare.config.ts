import {defineConfig} from "cf/config"

export default defineConfig(() => ({
  worker: {
    name: "kadr-site",
    compatibilityDate: "2026-12-28",
    domains: ["kadr.creatyvin.com"],
    assets: {htmlHandling: "auto-trailing-slash"}
  }
}))
