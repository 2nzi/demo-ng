# demo-ng

Démo d'un pipeline **data engineering / machine learning** complet sur la plateforme [Onyxia](https://datalab.sspcloud.fr) (SSPCloud), à partir des données publiques **DVF** (Demandes de Valeurs Foncières — département 75, Paris).

Le parcours va de l'ingestion de données brutes jusqu'à l'appel à un LLM, en passant par un ETL Spark, un entraînement suivi par MLflow et des accès S3. **Tout se fait depuis l'interface de datalab** : on provisionne les services et les instances, on renseigne le repo GitHub du code-server, et `init.sh` s'occupe du reste.

## Pipeline

```
CSV DVF 75 (data.gouv.fr)
        │
        ▼
01 · Ingestion Airflow  ──▶  PostgreSQL (table dvf_raw)
                                   │
                                   ▼
                          02 · ETL Spark (nettoyage + prix au m²)
                                   │
                                   ▼
                          S3 (Parquet : dvf/clean/)
                                   │
        ┌──────────────────────────┴───────────────────┐
        ▼                                              ▼
03 · Entraînement sklearn + tracking MLflow     04 / 05 · Accès S3 (pandas, s3fs)
                                                        │
                                                        ▼
                                              06 · Appel LLM (passerelle SSPCloud)
```

## Mise en place sur Onyxia

Sur [datalab.sspcloud.fr](https://datalab.sspcloud.fr), provisionner les instances **dans cet ordre** — le code-server vient en dernier.

### 1. Airflow — ingestion des données ⚠️ obligatoire

> **Sans cette étape, il n'y a pas de données** : tous les scripts de démo (`02` → `06`) dépendent de la table `dvf_raw` remplie par ce DAG.

1. Provisionner un service **Airflow** ;
2. Déposer le DAG `dags/01_ingest_dvf.py` dans l'instance (copie du fichier du repo, ou synchronisation Git selon ta configuration) ;
3. ⚠️ Adapter en tête du fichier les identifiants de **ta** base PostgreSQL (hôte, base, utilisateur, mot de passe — codés en dur pour la démo, voir [Sécurité](#sécurité)) ;
4. Dépauser le DAG puis le **déclencher** (`Trigger DAG w/ config`) et attendre le succès de la tâche ;
5. ✅ Vérifier que la table `dvf_raw` est peuplée dans PostgreSQL avant de passer à la suite.

### 2. PostgreSQL

Provisionner un service **PostgreSQL** (CloudNativePG). Il stocke la table brute `dvf_raw` — utilisée par Airflow (étape 1) puis par le ETL Spark (script `02`).

### 3. MLflow

Provisionner un service **MLflow** : le script `03_train_model.py` y enregistre paramètres, métriques et modèle de l'expérience `DVF_Prix_M2_Prediction`.

### 4. Metabase *(facultatif)*

Provisionner un service **Metabase** pour explorer visuellement les données — voir [Explorer les résultats](#metabase--exploration-des-données).

### 5. Instance code-server `vscode-pyspark` *(en dernier)*

C'est l'instance qui héberge le repo et exécute les scripts de démo `02` → `06`. À la création :

- **Image** : choisir **`vscode-pyspark`** (PySpark + Java préinstallés — indispensable pour `02_etl_spark.py`) ;
- **Dépôt Git** : renseigner `https://github.com/2nzi/demo-ng.git` — Onyxia **clone automatiquement le repo** au démarrage, pas besoin de `git clone` manuel ;
- **Secrets** (section avancée de la formule) : ajouter la variable **`LLM_API_KEY`** avec ta clé, obtenue via **AI Chat → Paramètres → Compte → Clé API**. Onyxia l'injecte automatiquement dans l'environnement de l'instance (utilisée par `06_call_llm.py`).

Puis, dans le terminal de l'instance :

```bash
bash init.sh
```

`init.sh` s'occupe de l'installation et de la configuration :

- installe les dépendances du `requirements.txt` dans un `.venv` dédié au repo (`uv` si disponible, sinon `venv` + `pip`) ;
- configure VS Code en thème clair ;
- fait en sorte que chaque nouveau terminal s'ouvre **dans le repo, avec le venv activé**, et lance le menu interactif `menu.sh` (choix des scripts `02` → `06` aux flèches, Entrée pour lancer, `q` pour quitter).

> 💡 Tu peux aussi coller l'URL raw du script — `https://raw.githubusercontent.com/2nzi/demo-ng/main/init.sh` — dans le champ **script d'initialisation** (réglages avancés) de la formule : il s'exécutera alors automatiquement à chaque démarrage de l'instance.

## Lancer la démo

**Prérequis** : l'étape 1 (Airflow) a été jouée et la table `dvf_raw` contient des données.

Lancer les scripts **dans l'ordre** — soit via le menu interactif (`./menu.sh`, lancé automatiquement à l'ouverture d'un terminal), soit manuellement :

```bash
python 02_etl_spark.py     # Postgres → nettoyage → S3 (Parquet)
python 03_train_model.py   # sklearn + tracking MLflow
python 04_get_S3.py        # lecture CSV S3 (pandas)
python 05_get_S3_s3fs.py   # exploration S3 (s3fs)
python 06_call_llm.py      # appel LLM (clé injectée par les secrets de l'instance)
```

## Scripts de la démo

### `dags/01_ingest_dvf.py` — Ingestion Airflow

DAG quotidien qui télécharge le CSV des DVF du département 75 (2023) et le charge dans la table `dvf_raw` de PostgreSQL.

- À déclencher depuis l'interface **Airflow** (étape 1 de la mise en place — pas besoin de Spark ni de venv ici).

### `02_etl_spark.py` — ETL Spark

- Lit `dvf_raw` depuis PostgreSQL via JDBC ;
- filtre les lignes sans valeur foncière / surface, calcule le **prix au m²** ;
- écrit le résultat en **Parquet** dans `s3a://<bucket>/dvf/clean/`.

> ⚠️ Le bucket et les identifiants PostgreSQL sont codés en dur pour la démo — voir [Sécurité](#sécurité).

### `03_train_model.py` — Entraînement + MLflow

- Relit le Parquet depuis S3 (bucket surchargé possible via `AWS_DEFAULT_BUCKET`) ;
- entraîne un `GradientBoostingRegressor` pour prédire le prix au m² ;
- loggue dans MLflow : paramètres (`n_estimators`, `max_depth`, features), métriques (`mae`, `rmse`, `r2`) et le modèle lui-même, dans l'expérience `DVF_Prix_M2_Prediction`.

### `04_get_S3.py` — Lecture S3 avec pandas

Lecture directe d'un CSV depuis le bucket personnel via `pd.read_csv` + `s3fs` (endpoint fourni par `AWS_S3_ENDPOINT`).

### `05_get_S3_s3fs.py` — Exploration S3 avec s3fs

- Listage du bucket public INSEE `donnees-insee` ;
- lecture du BPE 2019 (`diffusion/BPE/2019/BPE_ENS.csv`) en streaming.

### `06_call_llm.py` — Appel au LLM

Appel à la passerelle LLM de SSPCloud (`https://llm.lab.sspcloud.fr/api/chat/completions`).

**Clé API** : récupérée sur **AI Chat → Paramètres → Compte → Clé API**, puis ajoutée dans les **secrets de l'instance** à sa création sous le nom `LLM_API_KEY` (étape 5 de la mise en place). Onyxia l'injecte dans l'environnement : **aucun `export` à faire**.

Modèle utilisé : `qwen4-35b-moe` par défaut, modifiable via `LLM_MODEL`. Modèles disponibles sur la passerelle : `qwen3-8-27b`, `gemma4-26b-moe`, `qwen3-vl`, `qwen3-embedding-8b`, `inkling2-mini`, `qwen4-35b-moe`.

## Explorer les résultats

Une fois la démo lancée, les services Onyxia ont une interface web pour explorer ce qui a été produit — inutile de tout faire dans le terminal.

### MLflow — runs d'entraînement

Après le passage de `03_train_model.py`, ouvrir le service **MLflow** depuis datalab :

1. Aller dans l'expérience **`DVF_Prix_M2_Prediction`** ;
2. Ouvrir un run pour consulter :
   - les **paramètres** (`n_estimators`, `max_depth`, features) ;
   - les **métriques** (`mae`, `rmse`, `r2`) ;
   - les **artifacts** — le modèle sauvegardé (`gradient_boosting_model`), réchargeable directement ;
3. Relancer `03_train_model.py` autant de fois que voulu : chaque run est tracé, et l'onglet **Charts** permet de les **comparer** pour ajuster les hyperparamètres.

### Metabase — exploration des données

Provisionner un service **Metabase** sur datalab, puis le connecter à **PostgreSQL** :

1. Dans Metabase : **New → Connection → PostgreSQL** ;
2. Renseigner les identifiants de l'instance CNPG (hôte, port `5432`, base `defaultdb`, utilisateur et mot de passe — visibles sur la page du service **PostgreSQL** dans datalab) ;
3. Explorer la table **`dvf_raw`** :
   - **Ask a question / Query builder** : filtres et agrégations sans écrire de SQL (ex. nombre de ventes par commune) ;
   - **Éditeur SQL** : par exemple les 10 communes les plus vendeuses de 2023 —

     ```sql
     SELECT code_commune,
            COUNT(*)          AS nb_ventes,
            AVG(valeur_fonciere) AS prix_moyen
     FROM dvf_raw
     WHERE valeur_fonciere IS NOT NULL
     GROUP BY code_commune
     ORDER BY nb_ventes DESC
     LIMIT 10;
     ```

   - Enregistrer les questions dans un **dashboard** pour visualiser la donnée (Histogram, Bar, Line…).

> 💡 Metabase explore la table **brute** dans PostgreSQL (`dvf_raw`) ; les données nettoyées du ETL (`prix_m2`, en Parquet) restent côté S3 (`s3://<bucket>/dvf/clean/`) et sont relues par `03_train_model.py`.

## Variables d'environnement

| Variable | Utilisée par | Origine |
|---|---|---|
| `AWS_S3_ENDPOINT`, `AWS_ACCESS_KEY_ID`, `AWS_SECRET_ACCESS_KEY`, `AWS_SESSION_TOKEN` | `02`, `04`, `05` | Injectées automatiquement par Onyxia |
| `AWS_DEFAULT_BUCKET` | `03` | Facultatif (défaut : `antoineverdon`) |
| `LLM_API_KEY` | `06` | **Requise** — ajoutée dans les **secrets** de l'instance code-server à sa création (étape 5) |
| `LLM_MODEL` | `06` | Facultatif (défaut : `qwen4-35b-moe`) |

## Structure du repo

```
demo-ng/
├── dags/
│   └── 01_ingest_dvf.py   # DAG Airflow : ingestion DVF → PostgreSQL
├── 02_etl_spark.py        # ETL Spark : Postgres → nettoyage → S3 (Parquet)
├── 03_train_model.py      # sklearn + tracking MLflow
├── 04_get_S3.py           # Lecture CSV S3 avec pandas
├── 05_get_S3_s3fs.py      # Exploration S3 avec s3fs
├── 06_call_llm.py         # Appel LLM (passerelle SSPCloud)
├── init.sh                # Config environnement + installation des dépendances
├── menu.sh                # Lanceur interactif des scripts 02 → 06
├── requirements.txt       # scikit-learn, mlflow, s3fs
└── .env                   # Secrets locaux (ignoré par git)
```

## Sécurité

Le DAG `01` et le script `02` contiennent en l'état des **identifiants PostgreSQL codés en dur** (choix fait pour simplifier la démo — à adapter avec tes propres identifiants CNPG si tu reproduis la démo). Pour un usage plus sérieux :

- dans le DAG Airflow : stocker les identifiants dans les **Variables Airflow** (coffre-fort interne) — les lignes commentées dans `01_ingest_dvf.py` montrent comment ;
- dans les scripts : utiliser les **secrets injectés par Onyxia** (`POSTGRES_SECRETS_*`, déjà préparés en commentaire dans `02_etl_spark.py`) ou un fichier `.env` local (déjà ignoré par `.gitignore`).
