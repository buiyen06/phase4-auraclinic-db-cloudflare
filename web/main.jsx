import React from "react";
import { createRoot } from "react-dom/client";
import { Flower2, ArrowUpRight } from "lucide-react";
import "@fontsource/be-vietnam-pro/400.css";
import "@fontsource/be-vietnam-pro/600.css";
import "./base.css";
import Admin from "./Admin";
import Booking from "./Booking";
const admin = location.pathname.startsWith("/admin");
if (admin) document.title = "AuraClinic · Quản trị";
createRoot(document.getElementById("root")).render(
  <>
    <div className="mast">
      <div>
        <a href="/" className="brand">
          <Flower2 size={32} />
          AuraClinic
        </a>
        <a href={admin ? "/" : "/admin"}>
          {admin ? "Đặt lịch" : "Quản trị"} <ArrowUpRight size={16} />
        </a>
      </div>
    </div>
    <main>{admin ? <Admin Booking={Booking} /> : <Booking />}</main>
  </>,
);
