import React from "react";
import ReactDOM from "react-dom/client";
import "./index.css";
import { App } from "./App";
import { FloatingHUD } from "./components/FloatingHUD";

const params = new URLSearchParams(window.location.search);
const isHUD = params.get("window") === "hud";

ReactDOM.createRoot(document.getElementById("root")!).render(
  <React.StrictMode>{isHUD ? <FloatingHUD /> : <App />}</React.StrictMode>
);
