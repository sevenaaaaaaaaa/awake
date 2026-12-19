import { createApp } from "vue";
import App from "./App.vue";
import "./styles.css";
import { initializeThemes } from "./themes";
import "./themes.css";
import { applyPlatformAttribute } from "./platform";

applyPlatformAttribute();
initializeThemes();

createApp(App).mount("#app");
