const { onRequest } = require("firebase-functions/v2/https");
const logger = require("firebase-functions/logger");
const corsHandler = require("cors")({ origin: true });
const { GoogleGenAI } = require("@google/genai");

exports.analyzeSheetProxy = onRequest(
  {
    secrets: ["GEMINI_API_KEY"],
    timeoutSeconds: 300,
    memory: "512MiB",
  },
  async (req, res) => {
    return corsHandler(req, res, async () => {
      if (req.method === "OPTIONS") {
        res.status(204).send("");
        return;
      }

      if (req.method !== "POST") {
        res.status(405).send("Method Not Allowed");
        return;
      }

      try {
        let body = req.body;
        if (typeof body === "string") {
          body = JSON.parse(body);
        }

        const { base64Image, prompt, mimeType = "image/png" } = body;
        const apiKey = process.env.GEMINI_API_KEY;

        if (!apiKey) {
          res.status(500).json({
            error: "GEMINI_API_KEY missing in server environment variables.",
          });
          return;
        }

        const ai = new GoogleGenAI({ apiKey });

        const interaction = await ai.interactions.create({
          model: "gemini-4-hydrogen", // or "gemini-helium" / "gemini-4-neon"
          input: [
            { type: "text", text: prompt },
            { type: "image", data: base64Image, mime_type: mimeType },
          ],
        });

        res.status(200).json({
          text: interaction.output_text,
          raw: interaction,
        });
      } catch (error) {
        logger.error("Proxy Execution Error:", error);
        res.status(500).json({ error: error.message });
      }
    });
  }
);
