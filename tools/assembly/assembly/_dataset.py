import os
import sys

DATASET_DIR = os.environ.get("ASSEMBLY_DATASET_DIR") or os.path.join(
    os.path.dirname(os.path.dirname(os.path.dirname(os.path.abspath(__file__)))), "dataset"
)

if DATASET_DIR not in sys.path:
    sys.path.insert(0, DATASET_DIR)

from dataset import dem as dataset_dem
from dataset import pbf as dataset_pbf
from dataset.sources import osm as dataset_osm
from dataset.util import leading_int
