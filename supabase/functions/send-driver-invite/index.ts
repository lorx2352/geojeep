import { serve } from "https://deno.land/std@0.168.0/http/server.ts";

const RESEND_API_KEY = Deno.env.get("RESEND_API_KEY");

const corsHeaders = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
};

serve(async (req) => {
  if (req.method === "OPTIONS") {
    return new Response("ok", { headers: corsHeaders });
  }

  try {
    const { driver_email, driver_name, plate_number, license_number, operator_name } = await req.json();

    const emailHtml = `
      <div style="font-family: Arial, sans-serif; max-width: 600px; margin: auto; padding: 20px; border: 1px solid #e0e0e0; border-radius: 10px;">
        <h2 style="color: #134E5E;">GeoJeep Fleet Driver Invitation</h2>
        <p>Hello <strong>${driver_name}</strong>,</p>
        <p>You have been officially invited by <strong>${operator_name}</strong> to join their fleet on the GeoJeep network.</p>
        
        <div style="background-color: #f9f9f9; padding: 15px; border-radius: 8px; margin: 20px 0;">
          <p style="margin: 5px 0;"><strong>Assigned Jeepney Plate:</strong> ${plate_number}</p>
          <p style="margin: 5px 0;"><strong>Registered LTO License:</strong> ${license_number}</p>
        </div>

        <p>To accept this invitation and activate your driver account:</p>
        <ol>
          <li>Open the <strong>GeoJeep App</strong>.</li>
          <li>Go to <strong>Sign Up</strong> and select the <strong>Driver</strong> tab.</li>
          <li>Enter your email (<strong>${driver_email}</strong>) and password.</li>
          <li>Your fleet assignment will auto-populate and verify your vehicle credentials.</li>
        </ol>

        <p style="color: #888; font-size: 12px; margin-top: 30px;">If you were not expecting this invitation, you can disregard this email.</p>
      </div>
    `;

    const res = await fetch("https://api.resend.com/emails", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        Authorization: `Bearer ${RESEND_API_KEY}`,
      },
      body: JSON.stringify({
        from: "GeoJeep Fleet <onboarding@resend.dev>",
        to: [driver_email],
        subject: `GeoJeep Fleet Invitation - Assigned to ${plate_number}`,
        html: emailHtml,
      }),
    });

    const data = await res.json();
    return new Response(JSON.stringify(data), {
      headers: { ...corsHeaders, "Content-Type": "application/json" },
      status: 200,
    });
  } catch (error) {
    return new Response(JSON.stringify({ error: (error as Error).message }), {
      headers: { ...corsHeaders, "Content-Type": "application/json" },
      status: 400,
    });
  }
});