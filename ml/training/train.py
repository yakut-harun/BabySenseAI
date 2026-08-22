"""Baseline cry classifier training."""

from __future__ import annotations

import argparse
import hashlib
import json
import sys
from datetime import UTC, datetime
from pathlib import Path

import numpy as np
import tensorflow as tf
import yaml
from sklearn.utils.class_weight import compute_class_weight
from tensorflow import keras
from tensorflow.keras import layers
from tensorflow.keras.utils import register_keras_serializable

ML_ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(ML_ROOT))

from shared.constants import ALLOWED_LABELS, LABEL_TO_INDEX  # noqa: E402
from training.dataset import (  # noqa: E402
    build_xy,
    filter_rows_by_source,
    load_manifest,
    oversample_training_xy,
    rows_for_split,
)


class MacroF1Callback(keras.callbacks.Callback):
    """Track validation macro F1 for imbalanced cry labels."""

    def __init__(self, x_val: np.ndarray, y_val: np.ndarray) -> None:
        super().__init__()
        self._x_val = x_val
        self._y_val = y_val
        self.best_macro_f1 = 0.0

    def on_epoch_end(self, epoch: int, logs: dict | None = None) -> None:
        probabilities = self.model.predict(self._x_val, verbose=0)
        predictions = np.argmax(probabilities, axis=1)
        macro_f1 = self._macro_f1(self._y_val, predictions)
        if logs is not None:
            logs["val_macro_f1"] = macro_f1
        if macro_f1 > self.best_macro_f1:
            self.best_macro_f1 = macro_f1

    @staticmethod
    def _macro_f1(y_true: np.ndarray, y_pred: np.ndarray) -> float:
        scores: list[float] = []
        for label_index in range(len(ALLOWED_LABELS)):
            true_positives = np.sum((y_true == label_index) & (y_pred == label_index))
            predicted = np.sum(y_pred == label_index)
            actual = np.sum(y_true == label_index)
            if predicted == 0 or actual == 0:
                scores.append(0.0)
                continue
            precision = true_positives / predicted
            recall = true_positives / actual
            if precision + recall == 0:
                scores.append(0.0)
            else:
                scores.append(2 * precision * recall / (precision + recall))
        return float(np.mean(scores))


def set_seed(seed: int) -> None:
    np.random.seed(seed)
    tf.random.set_seed(seed)


def file_sha256(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as handle:
        for chunk in iter(lambda: handle.read(1024 * 1024), b""):
            digest.update(chunk)
    return digest.hexdigest()


@register_keras_serializable(package="babysense")
class FocalLoss(keras.losses.Loss):
    def __init__(self, gamma: float = 2.0, **kwargs) -> None:
        super().__init__(**kwargs)
        self.gamma = gamma

    def call(self, y_true: tf.Tensor, y_pred: tf.Tensor) -> tf.Tensor:
        y_true = tf.cast(y_true, tf.int32)
        y_true_one_hot = tf.one_hot(y_true, depth=len(ALLOWED_LABELS))
        epsilon = tf.keras.backend.epsilon()
        y_pred = tf.clip_by_value(y_pred, epsilon, 1.0 - epsilon)
        cross_entropy = -y_true_one_hot * tf.math.log(y_pred)
        weight = tf.pow(1.0 - y_pred, self.gamma)
        return tf.reduce_mean(tf.reduce_sum(weight * cross_entropy, axis=-1))

    def get_config(self) -> dict:
        config = super().get_config()
        config.update({"gamma": self.gamma})
        return config


def build_model(
    input_shape: tuple[int, int, int],
    num_classes: int,
    *,
    pretrained: str | None = None,
) -> tuple[keras.Model, keras.Model]:
    inputs = keras.Input(shape=input_shape, name="log_mel_rgb")
    weights = None if pretrained is None else "imagenet"
    base = keras.applications.MobileNetV3Small(
        input_shape=input_shape,
        include_top=False,
        weights=weights,
        pooling="avg",
        include_preprocessing=False,
    )
    base.trainable = weights is None
    # Features arrive in [0, 1] from both training and on-device extraction, but
    # MobileNetV3 weights expect [-1, 1]. Its built-in Rescaling assumes [0, 255],
    # which would squash the whole input into [-1, -0.992], so scale explicitly.
    x = layers.Rescaling(scale=2.0, offset=-1.0, name="to_imagenet_range")(inputs)
    x = base(x)
    x = layers.Dropout(0.35)(x)
    outputs = layers.Dense(num_classes, activation="softmax", name="cry_logits")(x)
    model = keras.Model(inputs=inputs, outputs=outputs, name="cry_classifier_v2")
    return model, base


def compile_model(
    model: keras.Model,
    *,
    learning_rate: float,
    loss_name: str,
    focal_gamma: float,
) -> None:
    loss = (
        FocalLoss(gamma=focal_gamma)
        if loss_name == "focal"
        else keras.losses.SparseCategoricalCrossentropy()
    )
    model.compile(
        optimizer=keras.optimizers.Adam(learning_rate),
        loss=loss,
        metrics=["accuracy"],
    )


def train(config_path: Path) -> Path:
    config = yaml.safe_load(config_path.read_text(encoding="utf-8"))
    seed = config["training"]["random_seed"]
    set_seed(seed)

    manifest_path = ML_ROOT / config["paths"]["manifest"]
    checkpoint_dir = ML_ROOT / config["paths"]["checkpoint_dir"]
    checkpoint_dir.mkdir(parents=True, exist_ok=True)

    rows = load_manifest(manifest_path)
    allowed_sources = config["training"].get("sources")
    train_sources = config["training"].get("train_sources")
    if allowed_sources:
        rows = filter_rows_by_source(rows, list(allowed_sources))

    train_rows = rows_for_split(rows, "train")
    if train_sources:
        train_rows = filter_rows_by_source(train_rows, list(train_sources))
    val_rows = rows_for_split(rows, "validation")

    augment = bool(config["training"].get("augment", False))
    aug_params = config["training"].get("augmentation_params")
    # Original clips stay unmodified; augmented variants are added by oversampling
    # so every class keeps its real signal alongside perturbed copies.
    x_train, y_train = build_xy(
        train_rows,
        augment=augment and not config["training"].get("oversample_minority"),
        augmentation_params=aug_params,
    )
    if config["training"].get("oversample_minority"):
        x_train, y_train = oversample_training_xy(
            x_train,
            y_train,
            target_per_class=config["training"].get("oversample_target_per_class"),
            min_per_class=config["training"].get("oversample_min_per_class"),
            augment=augment,
            augmentation_params=aug_params,
            seed=seed,
        )
    x_val, y_val = build_xy(val_rows)

    class_values = np.arange(len(ALLOWED_LABELS))
    class_weights_array = compute_class_weight(
        class_weight="balanced",
        classes=class_values,
        y=y_train,
    )
    class_weight = {
        int(index): float(weight) for index, weight in enumerate(class_weights_array)
    }
    multipliers = config["training"].get("class_weight_multipliers") or {}
    for label, multiplier in multipliers.items():
        if label in ALLOWED_LABELS:
            class_weight[LABEL_TO_INDEX[label]] *= float(multiplier)

    model_config = config["model"]
    model, base = build_model(
        tuple(model_config["input_shape"]),
        num_classes=len(ALLOWED_LABELS),
        pretrained=model_config.get("pretrained"),
    )
    compile_model(
        model,
        learning_rate=config["training"]["learning_rate"],
        loss_name=config["training"].get("loss", "cross_entropy"),
        focal_gamma=float(config["training"].get("focal_gamma", 2.0)),
    )

    callbacks = [
        MacroF1Callback(x_val, y_val),
        keras.callbacks.EarlyStopping(
            monitor="val_macro_f1",
            mode="max",
            patience=config["training"]["early_stopping_patience"],
            restore_best_weights=True,
        ),
        keras.callbacks.ModelCheckpoint(
            filepath=str(checkpoint_dir / "best.keras"),
            monitor="val_macro_f1",
            mode="max",
            save_best_only=True,
        ),
    ]

    freeze_epochs = int(model_config.get("freeze_base_epochs", 0))
    use_balanced_batches = bool(config["training"].get("balanced_batch_sampling", False))
    fit_kwargs = {
        "batch_size": config["training"]["batch_size"],
        "class_weight": class_weight,
        "callbacks": callbacks,
        "verbose": 1,
    }

    def run_fit(
        train_x: np.ndarray,
        train_y: np.ndarray,
        *,
        epochs: int,
        initial_epoch: int = 0,
    ):
        if use_balanced_batches:
            class_datasets = []
            weights = []
            for label_index in range(len(ALLOWED_LABELS)):
                class_x = train_x[train_y == label_index]
                if len(class_x) == 0:
                    continue
                dataset = tf.data.Dataset.from_tensor_slices((class_x, np.full(len(class_x), label_index, dtype=np.int32)))
                dataset = dataset.shuffle(min(len(class_x), 128), seed=seed).repeat()
                class_datasets.append(dataset)
                weights.append(1.0)
            sampling = tf.data.Dataset.sample_from_datasets(
                class_datasets,
                weights=weights,
                stop_on_empty_dataset=False,
            )
            steps = max(len(train_y) // config["training"]["batch_size"], 1)
            train_dataset = sampling.batch(config["training"]["batch_size"]).take(steps)
            return model.fit(
                train_dataset,
                validation_data=(x_val, y_val),
                epochs=epochs,
                initial_epoch=initial_epoch,
                steps_per_epoch=steps,
                **{key: value for key, value in fit_kwargs.items() if key != "batch_size"},
            )

        return model.fit(
            train_x,
            train_y,
            validation_data=(x_val, y_val),
            epochs=epochs,
            initial_epoch=initial_epoch,
            **fit_kwargs,
        )

    if freeze_epochs > 0 and model_config.get("pretrained"):
        history = run_fit(x_train, y_train, epochs=freeze_epochs)
        base.trainable = True
        compile_model(
            model,
            learning_rate=config["training"].get(
                "fine_tune_learning_rate",
                config["training"]["learning_rate"] / 10,
            ),
            loss_name=config["training"].get("loss", "cross_entropy"),
            focal_gamma=float(config["training"].get("focal_gamma", 2.0)),
        )
        remaining_epochs = max(config["training"]["epochs"] - freeze_epochs, 1)
        fine_tune_history = run_fit(
            x_train,
            y_train,
            epochs=remaining_epochs,
            initial_epoch=len(history.history["loss"]),
        )
        history.history = {
            key: history.history.get(key, []) + fine_tune_history.history.get(key, [])
            for key in set(history.history) | set(fine_tune_history.history)
        }
    else:
        history = run_fit(
            x_train,
            y_train,
            epochs=config["training"]["epochs"],
        )

    run_meta = {
        "trainedAt": datetime.now(UTC).isoformat(),
        "config": config_path.name,
        "trainSamples": len(train_rows),
        "validationSamples": len(val_rows),
        "finalValAccuracy": float(history.history["val_accuracy"][-1]),
        "finalValMacroF1": float(history.history.get("val_macro_f1", [0.0])[-1]),
        "labels": list(ALLOWED_LABELS),
        "manifestSha256": file_sha256(manifest_path),
        "classCounts": {
            split: {
                label: sum(row.label == label for row in rows_for_split(rows, split))
                for label in ALLOWED_LABELS
            }
            for split in ("train", "validation", "test")
        },
        "randomSeed": seed,
        "modelInputShape": config["model"]["input_shape"],
    }
    (checkpoint_dir / "training_run.json").write_text(
        json.dumps(run_meta, indent=2),
        encoding="utf-8",
    )

    print(f"Training complete. Checkpoint: {checkpoint_dir / 'best.keras'}")
    return checkpoint_dir / "best.keras"


def main() -> int:
    parser = argparse.ArgumentParser(description="Train baseline cry classifier.")
    parser.add_argument(
        "--config",
        type=Path,
        default=ML_ROOT / "configs" / "baseline_v4.yaml",
    )
    args = parser.parse_args()
    train(args.config)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
