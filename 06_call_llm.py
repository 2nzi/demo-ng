import os
import time

import requests

def call_llm():
    # 1. On récupère la clé, SANS valeur par défaut codée en dur
    api_key = os.getenv("LLM_API_KEY") 
    
    # Sécurité : on bloque le script si la clé n'est pas trouvée dans l'environnement
    if not api_key:
        raise ValueError("Erreur : La variable d'environnement LLM_API_KEY n'est pas définie. Pense à faire 'export LLM_API_KEY=...' dans ton terminal.")

    url = "https://llm.lab.sspcloud.fr/api/chat/completions"

    headers = {
        "Authorization": f"Bearer {api_key}",
        "Content-Type": "application/json"
    }

    # 2. Nom du modèle : par défaut qwen4-35b-moe (celui fourni par SSPCloud).
    #    Modèles dispo sur la passerelle : qwen3-8-27b, gemma4-26b-moe,
    #    qwen3-vl, qwen3-embedding-8b, inkling2-mini, qwen4-35b-moe.
    #    Override possible : export LLM_MODEL=...
    model = os.getenv("LLM_MODEL", "qwen4-35b-moe")

    payload = {
        "model": model,
        "messages": [
            {"role": "user", "content": "Bonjour, donne-moi le top 10 légendes du stade bretois."}
        ]
    }

    try:
        print(f"⏳ Appel au LLM ({model}) en cours — la génération peut prendre 1 à 2 minutes…")
        t0 = time.monotonic()
        resp = requests.post(url, headers=headers, json=payload)
        resp.raise_for_status() # Lève une erreur si le code HTTP n'est pas 200
        
        data = resp.json()
        print(f"✔ Réponse reçue en {time.monotonic() - t0:.1f} s.\n")
        print("Réponse du LLM :\n")
        print(data['choices'][0]['message']['content'])
        
    except requests.exceptions.HTTPError as http_err:
        print(f"Erreur HTTP : {http_err}")
        # Affiche le message d'erreur précis renvoyé par SSPCloud (ex: "Model not found")
        if resp.text:
            print(f"Détails : {resp.text}")
    except Exception as err:
        print(f"Une erreur inattendue est survenue : {err}")

if __name__ == "__main__":
    call_llm()